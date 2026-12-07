import logging
import os
import threading
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from uuid import UUID

import grpc
import biked_pb2
import biked_pb2_grpc
from analysis import AnalysisError, Measurements, measure_clip, report_metrics, summarize
from report import write_report


class Analyzer(biked_pb2_grpc.BikeFitServicer):
    def __init__(self):
        self.model = None
        self.lock = threading.Lock()

    def Analyze(self, request, context):
        try:
            root = Path(os.environ["MEDIA_ROOT"])
            if bool(request.front_id) == bool(request.rear_id):
                raise AnalysisError("Выберите один второй ракурс: спереди или сзади.")
            second_view = "front" if request.front_id else "rear"
            ids = [str(UUID(v)) for v in (request.side_id, request.front_id or request.rear_id)]
            if len(set(ids)) != 2 or request.height_cm <= 0 or not request.bike_model.strip():
                raise AnalysisError("Нужны два разных видео, рост и модель велосипеда.")
            weights = Path(os.environ.get("POSE_WEIGHTS", "/models/yolo11n-pose.pt"))
            if not weights.is_file():
                raise AnalysisError("На сервере отсутствуют веса YOLO Pose.")
            with self.lock:
                if self.model is None:
                    from ultralytics import YOLO
                    self.model = YOLO(str(weights), task="pose")
                values = []
                for i, identifier in enumerate(ids):
                    if not context.is_active():
                        context.abort(grpc.StatusCode.CANCELLED, "Анализ отменён.")
                    values.append(measure_clip(root / identifier, self.model, i == 0))
            measurements = Measurements(*values, second_view)
            metrics = report_metrics(measurements)
            summary, recommendations = summarize(metrics, request.previous_summary)
            try:
                report = write_report(metrics, [summary, *recommendations])
                if report:
                    explanation, checks = report
                    summary = f"{summary}\n\n{explanation}"
                    recommendations = list(dict.fromkeys([*recommendations, *checks]))
                    logging.info("Generated local LLM report")
            except (OSError, ValueError, KeyError, IndexError, TypeError) as exc:
                logging.warning("Local LLM report unavailable (%s)", type(exc).__name__)
            return biked_pb2.FitAnalysis(summary=summary, recommendations=recommendations)
        except (ValueError, OSError) as exc:
            reason = str(exc) if isinstance(exc, AnalysisError) else "Не удалось открыть входные данные."
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, reason)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    server = grpc.server(ThreadPoolExecutor(max_workers=1))
    biked_pb2_grpc.add_BikeFitServicer_to_server(Analyzer(), server)
    server.add_insecure_port(os.environ.get("ML_LISTEN", "127.0.0.1:50053"))
    server.start()
    server.wait_for_termination()
