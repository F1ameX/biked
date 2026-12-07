import unittest
from analysis import AnalysisError, Measurements, angle, measure_frames, measure_pose, summarize


class AnalysisTests(unittest.TestCase):
    def test_right_angle(self):
        self.assertAlmostEqual(angle((0, 0), (0, 10), (10, 10)), 90)

    def test_low_confidence(self):
        self.assertIsNone(measure_pose([[0, 0, .1]] * 17, True))

    def test_static_pose(self):
        with self.assertRaises(AnalysisError):
            summarize(Measurements([100] * 16, [.1]*16, "front"))

    def test_measured_result(self):
        text, guidance = summarize(Measurements([90]*12+[151]*12, [.4]*24, "rear"))
        self.assertIn("151°", text)
        self.assertIn("(сзади): 0.40", text)
        self.assertIn("151°", guidance[0])

    def test_comparison_requires_previous_measurement(self):
        measurement = Measurements([90]*12+[151]*12, [.1]*24, "front")
        _, first = summarize(measurement)
        self.assertEqual(len(first), 1)
        _, repeated = summarize(measurement, "Угол в коленном суставе сбоку при разгибании — 145°.")
        self.assertIn("изменение +6°", repeated[-1])

    def test_side_view_uses_one_leg_for_the_whole_clip(self):
        def pose(left, right):
            points = [[0, 0, 0] for _ in range(17)]
            for i, (x, y) in zip((11, 13, 15), ((0, 0), (0, 10), (10, 10))):
                points[i] = [x, y, left]
            for i, (x, y) in zip((12, 14, 16), ((20, 0), (20, 10), (20, 20))):
                points[i] = [x, y, right]
            return points

        frames = [pose(.95, .7), pose(.8, .99), pose(.95, .4)]
        self.assertEqual(measure_frames(frames, side_view=True), [90, 90, 90])
