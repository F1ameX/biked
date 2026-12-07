"""Measure side-view knee extension and frontal/rear knee tracking from COCO poses."""
from dataclasses import dataclass
from math import acos, degrees, dist
from pathlib import Path
import re
from statistics import median

MIN_CONFIDENCE = 0.65
SIDE_SAMPLE_HZ = 12
# Dynamic maximum knee extension reference (Ferrer-Roca et al., 2012).
KNEE_FLEXION_REFERENCE = (30, 40)
EXTENSION_LABEL = "пиковом разгибании"


class AnalysisError(ValueError):
    pass


def percentile(values, fraction):
    ordered = sorted(values)
    return ordered[round((len(ordered) - 1) * fraction)]


def angle(a, b, c):
    u = (a[0] - b[0], a[1] - b[1])
    v = (c[0] - b[0], c[1] - b[1])
    length = dist(a[:2], b[:2]) * dist(c[:2], b[:2])
    if length < 1:
        raise AnalysisError("Ключевые точки ноги совпадают.")
    return degrees(acos(max(-1, min(1, (u[0]*v[0] + u[1]*v[1]) / length))))


@dataclass
class Measurements:
    side: list
    second: list
    second_view: str


def leg_points(points, side):
    return [points[index + side] for index in (11, 13, 15)]


def measure_pose(points, side_view, side=0):
    legs = [leg_points(points, index) for index in range(2)]
    if side_view:
        leg = legs[side]
        if min(p[2] for p in leg) >= MIN_CONFIDENCE:
            return angle(*leg)
    else:
        hip_width = abs(legs[0][0][0] - legs[1][0][0])
        if hip_width >= 8 and min(p[2] for leg in legs for p in leg) >= MIN_CONFIDENCE:
            # Frontal-plane lateral deviation relative to the hip-to-ankle line.
            offsets = []
            for hip, knee, ankle in legs:
                if ankle[1] - hip[1] <= 5:
                    return None
                t = (knee[1] - hip[1]) / (ankle[1] - hip[1])
                offsets.append(abs(knee[0] - hip[0] - t * (ankle[0] - hip[0])) / hip_width)
            return max(offsets)
    return None


def measure_frames(poses, side_view):
    side = 0
    if side_view:
        def score(index):
            confidences = [min(p[2] for p in leg_points(pose, index)) for pose in poses if pose is not None]
            usable = [confidence for confidence in confidences if confidence >= MIN_CONFIDENCE]
            return len(usable), median(usable) if usable else 0
        side = max(range(2), key=score)
    values = []
    for pose in poses:
        measured = None
        if pose is not None:
            try:
                measured = measure_pose(pose, side_view, side)
            except AnalysisError:
                pass
        values.append(measured)
    return values if side_view else [value for value in values if value is not None]


def measure_clip(path: Path, model, side_view):
    import cv2
    from math import isfinite

    capture = cv2.VideoCapture(str(path))
    try:
        count = capture.get(cv2.CAP_PROP_FRAME_COUNT)
        fps = capture.get(cv2.CAP_PROP_FPS)
        if not capture.isOpened() or not all(isfinite(x) and x > 0 for x in (count, fps)) or count/fps < 2:
            raise AnalysisError("Требуется читаемое видео не короче двух секунд.")
        poses = []
        # Sample densely enough to observe several revolutions instead of averaging still frames.
        frames = min(int(count), max(1, round(6*fps)))
        sample_hz = SIDE_SAMPLE_HZ if side_view else 6
        samples = min(frames, max(1, round(frames * sample_hz / fps)))
        for i in range(samples):
            capture.set(cv2.CAP_PROP_POS_FRAMES, i*frames//samples)
            poses.append(None)
            ok, frame = capture.read()
            if not ok:
                continue
            result = model.predict(frame, verbose=False, imgsz=640)[0]
            keypoints = result.keypoints
            if keypoints is None or len(keypoints.data) != 1:
                continue
            poses[-1] = keypoints.data[0].cpu().tolist()

        values = measure_frames(poses, side_view)
        if sum(value is not None for value in values) < max(10, samples // 2):
            raise AnalysisError("Недостаточно кадров с уверенно видимыми тазом, коленями и стопами одного велосипедиста.")
        return values
    finally:
        capture.release()


def measure_extension(side):
    usable = [value for value in side if value is not None]
    excursion = percentile(usable, .9) - percentile(usable, .1)
    if excursion < 15:
        raise AnalysisError("На видеозаписи сбоку недостаточно движения педалей для анализа.")

    peaks = []
    for index, value in enumerate(side):
        if value is None or index < 3 or index + 3 >= len(side):
            continue
        neighborhood = [(i, side[i]) for i in range(index-3, index+4) if side[i] is not None]
        if len(neighborhood) < 5 or max(neighborhood, key=lambda item: item[1])[0] != index:
            continue
        before = [angle for angle in side[max(0, index-8):index] if angle is not None]
        after = [angle for angle in side[index+1:index+9] if angle is not None]
        if before and after and value - max(min(before), min(after)) >= 15:
            peaks.append(value)

    if len(peaks) < 2:
        raise AnalysisError("На боковом видео нужно видеть как минимум два полных оборота педалей.")
    return round(median(peaks)), round(excursion)


def report_metrics(m: Measurements):
    extension, excursion = measure_extension(m.side)
    flexion = 180 - extension
    low, high = KNEE_FLEXION_REFERENCE
    if flexion > high:
        assessment = "Угол сгибания колена выше рекомендуемого диапазона"
    elif flexion < low:
        assessment = "Угол сгибания колена ниже рекомендуемого диапазона"
    else:
        assessment = "Угол сгибания колена в рекомендуемом диапазоне"
    return {
        "knee_extension_deg": extension,
        "knee_flexion_deg": flexion,
        "knee_flexion_assessment": assessment,
        "knee_range_deg": excursion,
        "knee_offset_hip_width_ratio": round(median(m.second), 2),
        "second_view": m.second_view,
        "usable_side_frames": sum(value is not None for value in m.side),
        "usable_second_frames": len(m.second),
    }


def saddle_plan(flexion):
    low, high = KNEE_FLEXION_REFERENCE
    deviation = max(low - flexion, flexion - high)
    if deviation <= 0:
        return "keep", 0
    if deviation <= 2:
        return "borderline", 0
    # Trial steps for a rough 2D estimate, independent of any conversion to millimeters.
    return ("raise" if flexion > high else "lower"), (10 if deviation >= 10 else 5)


def saddle_action(flexion):
    plan, step = saddle_plan(flexion)
    if plan == "keep":
        return "Оставьте текущую высоту седла."
    if plan == "borderline":
        return "Пока оставьте высоту седла. Замер близок к границе рекомендуемого диапазона."

    direction = "поднять" if plan == "raise" else "опустить"
    return (f"Отметьте текущую высоту и попробуйте {direction} седло на {step} мм. "
            "Проверьте ощущения на станке. Если стало менее удобно, вернитесь к исходной высоте.")


def summarize(metrics, previous_summary: str = ""):
    extension = metrics["knee_extension_deg"]
    flexion = metrics["knee_flexion_deg"]
    excursion = metrics["knee_range_deg"]
    offset = metrics["knee_offset_hip_width_ratio"]
    low, high = KNEE_FLEXION_REFERENCE
    view = "спереди" if metrics["second_view"] == "front" else "сзади"
    summary = (f"{metrics['knee_flexion_assessment']}. При {EXTENSION_LABEL} угол в суставе — "
               f"{extension}°, сгибание от прямой ноги — {flexion}° (рекомендуемый диапазон {low}–{high}°). "
               f"Диапазон движения — {excursion}°. Отклонение колена от линии таз–стопа "
               f"в долях ширины таза ({view}): {offset:.2f}.")
    recommendations = [saddle_action(flexion)]
    previous = re.search(rf"при {EXTENSION_LABEL} угол в суставе — (\d{{1,3}})°", previous_summary, re.I)
    if previous:
        before = int(previous.group(1))
        if 0 < before <= 180:
            delta = extension - before
            change = f"изменение {delta:+d}°" if delta else "без изменения"
            recommendations.append(
                f"В прошлой сессии для этого велосипеда угол при {EXTENSION_LABEL} был {before}°, "
                f"сейчас {extension}° ({change}). Сравнивайте записи при одинаковом ракурсе и нагрузке."
            )
    return summary, recommendations
