package org.guardian.guardian_app

import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.abs
import kotlin.math.sqrt

/**
 * Pure, deterministic port of lib/adapters/motion_detector.dart.
 *
 * Inputs are axis values already normalized to g and timestamps in elapsed
 * milliseconds from a monotonic clock. This class has no Android dependencies,
 * timers, persistence, UI, or escalation side effects.
 */
data class MotionClassifierConfig(
    val freeFallThresholdG: Double = 0.5,
    val freeFallMinMs: Long = 80L,
    val impactThresholdG: Double = 2.5,
    val impactWithinMsOfFreeFall: Long = 1_000L,
    val impactSettleMs: Long = 500L,
    val stillnessWindowMs: Long = 3_000L,
    val stillnessToleranceG: Double = 0.15,
    val maxSampleGapMs: Long = 500L,
    val inactivityMs: Long = 20L * 60L * 1_000L,
    val motionToleranceG: Double = 0.08,
    val inactivityMaxGapMs: Long = 10_000L,
)

enum class MotionDetectionType(val wireName: String) {
    FALL_PATTERN("fall_pattern"),
    INACTIVITY("inactivity"),
}

data class MotionDetectionEvent(
    val type: MotionDetectionType,
    /** Monotonic elapsed time of the sample completing the event, in ms. */
    val observedAtElapsedMs: Long,
    val details: Map<String, Any>,
)

private enum class FallPhase { WATCHING, FREE_FALL, ARMED, SETTLING, STILL }

class MotionClassifier(
    private val config: MotionClassifierConfig = MotionClassifierConfig(),
) {
    private var phase = FallPhase.WATCHING
    private var freeFallStartMs = 0L
    private var freeFallEndMs = 0L
    private var impactAtMs = 0L
    private var stillSinceMs = 0L
    private var peakG = 0.0
    private var minG = 0.0

    private var lastMotionMs: Long? = null
    private var inactivityFired = false
    private var lastSampleMs: Long? = null

    /**
     * Feed one accelerometer sample. xG/yG/zG include gravity and are in g.
     * Samples are processed in arrival order to preserve Dart parity; callers
     * must supply elapsed-realtime timestamps, never wall-clock timestamps.
     */
    fun feed(xG: Double, yG: Double, zG: Double, elapsedMs: Long): List<MotionDetectionEvent> {
        val output = mutableListOf<MotionDetectionEvent>()
        val previous = lastSampleMs
        val gap = if (previous == null) 0L else elapsedMs - previous
        val magnitude = sqrt(xG * xG + yG * yG + zG * zG)

        feedInactivity(elapsedMs, magnitude, gap, output)
        feedFall(elapsedMs, magnitude, gap, output)
        lastSampleMs = elapsedMs
        return output
    }

    private fun feedInactivity(
        timestampMs: Long,
        magnitudeG: Double,
        gapMs: Long,
        output: MutableList<MotionDetectionEvent>,
    ) {
        val moving = abs(magnitudeG - 1.0) > config.motionToleranceG
        val previousMotion = lastMotionMs
        if (previousMotion == null || moving || gapMs > config.inactivityMaxGapMs) {
            lastMotionMs = timestampMs
            inactivityFired = false
            return
        }
        if (!inactivityFired && timestampMs - previousMotion >= config.inactivityMs) {
            inactivityFired = true
            output += MotionDetectionEvent(
                type = MotionDetectionType.INACTIVITY,
                observedAtElapsedMs = timestampMs,
                details = mapOf(
                    "stillForMs" to (timestampMs - previousMotion),
                    "inactivityMs" to config.inactivityMs,
                    "confidence" to "low",
                ),
            )
        }
    }

    private fun resetFall() {
        phase = FallPhase.WATCHING
    }

    private fun feedFall(
        timestampMs: Long,
        magnitudeG: Double,
        gapMs: Long,
        output: MutableList<MotionDetectionEvent>,
    ) {
        if (phase != FallPhase.WATCHING && gapMs > config.maxSampleGapMs) {
            resetFall()
        }

        val freeFalling = magnitudeG < config.freeFallThresholdG
        val impact = magnitudeG >= config.impactThresholdG

        when (phase) {
            FallPhase.WATCHING -> {
                if (freeFalling) {
                    phase = FallPhase.FREE_FALL
                    freeFallStartMs = timestampMs
                    minG = magnitudeG
                }
            }
            FallPhase.FREE_FALL -> {
                if (freeFalling) {
                    minG = minOf(minG, magnitudeG)
                } else if (timestampMs - freeFallStartMs >= config.freeFallMinMs) {
                    phase = FallPhase.ARMED
                    freeFallEndMs = timestampMs
                    evaluateArmed(timestampMs, magnitudeG, impact)
                } else {
                    resetFall()
                }
            }
            FallPhase.ARMED -> evaluateArmed(timestampMs, magnitudeG, impact)
            FallPhase.SETTLING -> {
                if (timestampMs - impactAtMs >= config.impactSettleMs) {
                    phase = FallPhase.STILL
                    stillSinceMs = timestampMs
                    checkStill(timestampMs, magnitudeG, output)
                }
            }
            FallPhase.STILL -> checkStill(timestampMs, magnitudeG, output)
        }
    }

    private fun evaluateArmed(timestampMs: Long, magnitudeG: Double, impact: Boolean) {
        if (timestampMs - freeFallEndMs > config.impactWithinMsOfFreeFall) {
            resetFall()
            return
        }
        if (impact) {
            phase = FallPhase.SETTLING
            impactAtMs = timestampMs
            peakG = magnitudeG
        }
    }

    private fun checkStill(
        timestampMs: Long,
        magnitudeG: Double,
        output: MutableList<MotionDetectionEvent>,
    ) {
        if (abs(magnitudeG - 1.0) > config.stillnessToleranceG) {
            resetFall()
            return
        }
        val stillForMs = timestampMs - stillSinceMs
        if (stillForMs >= config.stillnessWindowMs) {
            output += MotionDetectionEvent(
                type = MotionDetectionType.FALL_PATTERN,
                observedAtElapsedMs = timestampMs,
                details = mapOf(
                    "peakG" to roundTwoDecimals(peakG),
                    "minG" to roundTwoDecimals(minG),
                    "freeFallMs" to (freeFallEndMs - freeFallStartMs),
                    "stillForMs" to stillForMs,
                ),
            )
            resetFall()
        }
    }

    private fun roundTwoDecimals(value: Double): Double =
        BigDecimal(value).setScale(2, RoundingMode.HALF_UP).toDouble()

    companion object {
        const val STANDARD_GRAVITY_MPS2 = 9.80665

        /** Convert Android SensorEvent values and its monotonic nanosecond timestamp. */
        fun elapsedSample(
            xMetersPerSecondSquared: Double,
            yMetersPerSecondSquared: Double,
            zMetersPerSecondSquared: Double,
            timestampNanos: Long,
        ): NormalizedMotionSample = NormalizedMotionSample(
            xG = xMetersPerSecondSquared / STANDARD_GRAVITY_MPS2,
            yG = yMetersPerSecondSquared / STANDARD_GRAVITY_MPS2,
            zG = zMetersPerSecondSquared / STANDARD_GRAVITY_MPS2,
            elapsedMs = timestampNanos / 1_000_000L,
        )
    }
}

data class NormalizedMotionSample(
    val xG: Double,
    val yG: Double,
    val zG: Double,
    val elapsedMs: Long,
)
