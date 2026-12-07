import unittest
from analysis import AnalysisError, Measurements, angle, measure_pose, summarize


class AnalysisTests(unittest.TestCase):
    def test_right_angle(self):
        self.assertAlmostEqual(angle((0, 0), (0, 10), (10, 10)), 90)

    def test_low_confidence(self):
        self.assertIsNone(measure_pose([[0, 0, .1]] * 17, True))

    def test_static_pose(self):
        with self.assertRaises(AnalysisError):
            summarize(Measurements([100] * 16, [.1]*16, [.1]*16))

    def test_measured_result(self):
        text, guidance = summarize(Measurements([90]*12+[151]*12, [.4]*24, [.1]*24))
        self.assertIn("151°", text)
        self.assertIn("камерой", guidance[0])

    def test_comparison_requires_previous_measurement(self):
        measurement = Measurements([90]*12+[151]*12, [.1]*24, [.1]*24)
        _, first = summarize(measurement)
        self.assertEqual(len(first), 1)
        _, repeated = summarize(measurement, "Угол в коленном суставе сбоку при разгибании — 145°.")
        self.assertIn("изменение +6°", repeated[-1])
