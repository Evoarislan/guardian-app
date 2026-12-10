package org.guardian.guardian_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import java.io.BufferedReader
import java.io.InputStreamReader

class MotionClassifierTest {
    private data class ExpectedEvent(
        val type: String,
        val timestampMs: Long,
        val details: Map<String, String>,
    )

    private data class FixtureCase(
        val name: String,
        val config: Map<String, Long> = emptyMap(),
        val samples: MutableList<List<String>> = mutableListOf(),
        val expected: MutableList<ExpectedEvent> = mutableListOf(),
    )

    @Test
    fun sharedVersionedFixturesMatchExpectedEvents() {
        val cases = readFixtures()
        assertFalse("Fixture file must contain cases", cases.isEmpty())

        for (fixture in cases) {
            val config = MotionClassifierConfig(
                inactivityMs = fixture.config["inactivityMs"] ?: 20L * 60L * 1_000L,
            )
            val classifier = MotionClassifier(config)
            val actual = fixture.samples.flatMap { sample ->
                classifier.feed(
                    xG = sample[1].toDouble(),
                    yG = sample[2].toDouble(),
                    zG = sample[3].toDouble(),
                    elapsedMs = sample[0].toLong(),
                )
            }

            assertEquals("event count for ${fixture.name}", fixture.expected.size, actual.size)
            fixture.expected.zip(actual).forEach { (expected, observed) ->
                assertEquals("event type for ${fixture.name}", expected.type, observed.type.wireName)
                assertEquals("event timestamp for ${fixture.name}", expected.timestampMs, observed.observedAtElapsedMs)
                expected.details.forEach { (key, value) ->
                    assertEquals(
                        "detail $key for ${fixture.name}",
                        value,
                        observed.details[key].toString(),
                    )
                }
            }
        }
    }

    @Test
    fun androidSensorUnitsAndMonotonicTimestampAreNormalized() {
        val sample = MotionClassifier.elapsedSample(
            xMetersPerSecondSquared = 0.0,
            yMetersPerSecondSquared = MotionClassifier.STANDARD_GRAVITY_MPS2 * 2.5,
            zMetersPerSecondSquared = 0.0,
            timestampNanos = 12_345_678_901L,
        )
        assertEquals(2.5, sample.yG, 0.0000001)
        assertEquals(12_345L, sample.elapsedMs)
    }

    @Test
    fun defaultsMatchDartPhoneSensorConfig() {
        val config = MotionClassifierConfig()
        assertEquals(0.5, config.freeFallThresholdG, 0.0)
        assertEquals(80L, config.freeFallMinMs)
        assertEquals(2.5, config.impactThresholdG, 0.0)
        assertEquals(1_000L, config.impactWithinMsOfFreeFall)
        assertEquals(500L, config.impactSettleMs)
        assertEquals(3_000L, config.stillnessWindowMs)
        assertEquals(0.15, config.stillnessToleranceG, 0.0)
        assertEquals(500L, config.maxSampleGapMs)
        assertEquals(1_200_000L, config.inactivityMs)
        assertEquals(0.08, config.motionToleranceG, 0.0)
        assertEquals(10_000L, config.inactivityMaxGapMs)
    }

    @Test
    fun duplicateAndOutOfOrderTimestampsAreProcessedInArrivalOrderLikeDart() {
        val classifier = MotionClassifier(
            MotionClassifierConfig(inactivityMs = 1_000L),
        )
        classifier.feed(0.0, 1.0, 0.0, 1_000L)
        classifier.feed(0.0, 1.0, 0.0, 1_000L)
        val events = classifier.feed(0.0, 1.0, 0.0, 900L)
        assertTrueNoEvents(events)
    }

    private fun assertTrueNoEvents(events: List<MotionDetectionEvent>) {
        assertEquals(emptyList<MotionDetectionEvent>(), events)
    }

    private fun readFixtures(): List<FixtureCase> {
        val stream = javaClass.classLoader?.getResourceAsStream("motion_classifier_v1.tsv")
            ?: error("Missing shared fixture resource motion_classifier_v1.tsv")
        val cases = mutableListOf<FixtureCase>()
        var current: FixtureCase? = null
        BufferedReader(InputStreamReader(stream)).useLines { lines ->
            lines.forEach { line ->
                if (line.isBlank() || line.startsWith("#")) return@forEach
                val fields = line.split('|')
                when (fields[0]) {
                    "case" -> {
                        current = FixtureCase(
                            name = fields[1],
                            config = fields.drop(2).associate { entry ->
                                val pair = entry.split('=')
                                pair[0] to pair[1].toLong()
                            },
                        )
                        cases += current!!
                    }
                    "sample" -> current!!.samples += fields.drop(1)
                    "expect" -> {
                        val details = fields.getOrNull(3).orEmpty()
                            .split(';')
                            .filter { it.isNotBlank() }
                            .associate { entry ->
                                val pair = entry.split('=')
                                pair[0] to pair[1]
                            }
                        current!!.expected += ExpectedEvent(
                            type = fields[1],
                            timestampMs = fields[2].toLong(),
                            details = details,
                        )
                    }
                    else -> error("Unknown fixture record: $line")
                }
            }
        }
        return cases
    }
}
