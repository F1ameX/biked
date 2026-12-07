"""Measure side-view knee extension and frontal/rear knee tracking from COCO poses."""
from dataclasses import dataclass
from math import acos, degrees, dist
from pathlib import Path
import re
from statistics import median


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
    front: list
    rear: list


def measure_pose(points, side_view):
    legs = [(points[hip], points[knee], points[ankle]) for hip, knee, ankle in ((11, 13, 15), (12, 14, 16))]
    if side_view:
        leg = max(legs, key=lambda group: min(p[2] for p in group))
        if min(p[2] for p in leg) >= .65:
            return angle(*leg)
    else:
        hip_width = abs(legs[0][0][0] - legs[1][0][0])
        if hip_width >= 8 and min(p[2] for leg in legs for p in leg) >= .65:
            # Frontal-plane lateral deviation relative to the hip-to-ankle line.
            offsets = []
            for hip, knee, ankle in legs:
                if ankle[1] - hip[1] <= 5:
                    return None
                t = (knee[1] - hip[1]) / (ankle[1] - hip[1])
                offsets.append(abs(knee[0] - hip[0] - t * (ankle[0] - hip[0])) / hip_width)
            return max(offsets)
    return None


def measure_clip(path: Path, model, side_view):
    import cv2
    from math import isfinite

    capture = cv2.VideoCapture(str(path))
    try:
        count = capture.get(cv2.CAP_PROP_FRAME_COUNT)
        fps = capture.get(cv2.CAP_PROP_FPS)
        if not capture.isOpened() or not all(isfinite(x) and x > 0 for x in (count, fps)) or count/fps < 2:
            raise AnalysisError("Требуется читаемое видео не короче двух секунд.")
        values = []
        # Sample densely enough to observe several revolutions instead of averaging still frames.
        frames = min(int(count), max(1, round(6*fps)))
        samples = min(36, frames)
        for i in range(samples):
            capture.set(cv2.CAP_PROP_POS_FRAMES, i*(frames-1)//max(1,samples-1))
            ok, frame = capture.read()
            if not ok:
                continue
            result = model.predict(frame, verbose=False, imgsz=640)[0]
            keypoints = result.keypoints
            if keypoints is None or len(keypoints.data) != 1:
                continue
            measured = measure_pose(keypoints.data[0].cpu().tolist(), side_view)
            if measured is not None:
                values.append(measured)
        if len(values) < max(10, samples//2):
            raise AnalysisError("Недостаточно кадров с уверенно видимыми тазом, коленями и стопами одного велосипедиста.")
        return values
    finally:
        capture.release()


def summarize(m: Measurements, previous_summary: str = ""):
    extension = percentile(m.side, .9)
    excursion = extension - percentile(m.side, .1)
    if excursion < 15:
        raise AnalysisError("На видеозаписи сбоку недостаточно движения педалей для анализа.")
    front, rear = median(m.front), median(m.rear)
    summary = (f"Угол в коленном суставе сбоку при разгибании — {extension:.0f}°. "
               f"Диапазон движения — {excursion:.0f}°. Отклонение колена от линии таз–стопа "
               f"в долях ширины таза: спереди {front:.2f}, сзади {rear:.2f}.")
    if abs(front-rear) > .20:
        guidance = "Измерения спереди и сзади расходятся. Повторите запись с камерой по оси велосипеда."
    else:
        guidance = f"При сравнении вариантов посадки используйте измеренный угол {extension:.0f}° как исходное значение и повторите запись при той же нагрузке."
    recommendations = [guidance]
    previous = re.search(r"при разгибании — (\d{1,3})°", previous_summary)
    if previous:
        before = int(previous.group(1))
        if 0 < before <= 180:
            delta = round(extension) - before
            change = f"изменение {delta:+d}°" if delta else "без изменения"
            recommendations.append(
                f"В прошлой сессии для этого велосипеда угол при разгибании был {before}°, "
                f"сейчас {extension:.0f}° ({change}). Сравнивайте записи при одинаковом ракурсе и нагрузке."
            )
    return summary, recommendations
