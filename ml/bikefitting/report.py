"""Generate a local text report from validated measurements and fixed observations."""
import json
import os
import urllib.request


def write_report(metrics, observations):
    endpoint = os.environ.get("FIT_LLM_URL")
    if not endpoint:
        return None

    schema = {
        "type": "object",
        "properties": {
            "analysis": {"type": "string"},
            "recommendations": {"type": "array", "minItems": 1, "maxItems": 2,
                                "items": {"type": "string"}},
        },
        "required": ["analysis", "recommendations"],
        "additionalProperties": False,
    }
    payload = {
        "model": "biked-fit",
        "temperature": 0,
        "max_tokens": 250,
        "response_format": {"type": "json_schema", "json_schema": {"name": "bike_fit", "schema": schema}},
        "messages": [
            {"role": "system", "content": (
                "Ты помощник по велопосадке. Пиши кратко на русском. Числовые измерения уже "
                "показаны пользователю отдельно. Поле analysis — одно предложение без чисел: "
                "объясни вывод knee_flexion_assessment о сгибании колена относительно ориентира. "
                "Этот вывод готов и не подлежит пересмотру. Второй ракурс даёт отдельное наблюдение "
                "за боковым движением колена. Учитывай ракурс из second_view. "
                "В recommendations предложи до двух конкретных действий из этого списка: "
                "закрепить камеру, снять полный ход ног, повторить оба ракурса при одинаковой "
                "нагрузке и сравнить с прошлой записью. Не предлагай менять настройки велосипеда. "
                "Не делай вывода о здоровье или правильности посадки. Верни JSON без чисел в тексте."
            )},
            {"role": "user", "content": json.dumps(
                {"measurements": metrics, "observations": observations}, ensure_ascii=False)},
        ],
    }
    request = urllib.request.Request(
        endpoint.rstrip("/") + "/v1/chat/completions",
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=45) as response:
        raw = json.load(response)["choices"][0]["message"]["content"]
    result = json.loads(raw)
    analysis = result["analysis"]
    recommendations = result["recommendations"]
    if (not isinstance(analysis, str) or not 1 <= len(analysis.strip()) <= 850
            or not isinstance(recommendations, list) or not 1 <= len(recommendations) <= 2
            or not all(isinstance(item, str) and 1 <= len(item.strip()) <= 400 for item in recommendations)
            or any(character.isdigit() for text in [analysis, *recommendations] for character in text)):
        raise ValueError("Invalid result shape")
    return analysis.strip(), [item.strip() for item in recommendations]
