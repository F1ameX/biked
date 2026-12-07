import unittest
from analysis import (
    AnalysisError, Measurements, angle, measure_extension, measure_frames, measure_pose,
    report_metrics, saddle_action, summarize,
)


def pedaling(peak):
    return [90, 95, 103, 115, 127, peak, 127, 115, 103, 95] * 3


class AnalysisTests(unittest.TestCase):
    def test_right_angle(self):
        self.assertAlmostEqual(angle((0, 0), (0, 10), (10, 10)), 90)

    def test_low_confidence(self):
        self.assertIsNone(measure_pose([[0, 0, .1]] * 17, True))

    def test_static_pose(self):
        with self.assertRaises(AnalysisError):
            measure_extension([100] * 16)

    def test_single_movement_does_not_produce_an_assessment(self):
        with self.assertRaises(AnalysisError):
            measure_extension(pedaling(145)[:10] + [90] * 20)

    def test_median_peak_ignores_isolated_high_measurement(self):
        side = pedaling(141)
        side[4], side[15] = None, 173
        self.assertEqual(measure_extension(side)[0], 141)

    def test_measured_assessments(self):
        for peak, label in (
            (135, "выше рекомендуемого диапазона"),
            (140, "в рекомендуемом диапазоне"),
            (150, "в рекомендуемом диапазоне"),
            (151, "ниже рекомендуемого диапазона"),
        ):
            with self.subTest(peak=peak):
                metrics = report_metrics(Measurements(pedaling(peak), [.4]*24, "rear"))
                text, guidance = summarize(metrics)
                self.assertIn(label, text)
                self.assertIn(f"{180 - peak}°", text)
                self.assertIn("(сзади): 0.40", text)
                self.assertEqual(guidance[0], saddle_action(180 - peak))

    def test_saddle_action_uses_bounded_trial_steps(self):
        for flexion, expected in (
            (45, "поднять седло на 5 мм"),
            (50, "поднять седло на 10 мм"),
            (25, "опустить седло на 5 мм"),
            (20, "опустить седло на 10 мм"),
            (39, "Оставьте текущую высоту"),
            (41, "Пока оставьте высоту"),
            (29, "Пока оставьте высоту"),
        ):
            with self.subTest(flexion=flexion):
                self.assertIn(expected, saddle_action(flexion))

    def test_comparison_requires_same_measurement_method(self):
        metrics = report_metrics(Measurements(pedaling(145), [.1]*24, "front"))
        _, old = summarize(metrics, "Угол в коленном суставе сбоку при разгибании — 130°.")
        self.assertEqual(len(old), 1)
        _, repeated = summarize(metrics, "При пиковом разгибании угол в суставе — 141°.")
        self.assertIn("изменение +4°", repeated[-1])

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
