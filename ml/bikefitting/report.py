"""Explain the measured knee angle using the local language model."""
import json
import os
import urllib.request


from analysis import saddle_plan


EXPLANATIONS = {
    "raise": [
        "При более высоком седле нога сможет чуть больше разогнуться в нижней части оборота.",
        "Колено остаётся слишком согнутым, и небольшой подъём седла поможет ноге больше разогнуться.",
    ],
    "lower": [
        "При более низком седле колено сохранит больший сгиб в нижней части оборота.",
        "Колено разгибается слишком сильно, и небольшое опускание седла поможет сохранить больший сгиб.",
    ],
    "keep": [
        "Сгибание колена в рекомендуемом диапазоне, поэтому по этому замеру менять высоту не требуется.",
        "В нижней части оборота сгибание колена остаётся в рекомендуемом диапазоне.",
    ],
    "borderline": [
        "Разница с границей рекомендуемого диапазона мала для вывода об изменении высоты по этому замеру.",
        "Сгибание близко к границе рекомендуемого диапазона, поэтому лучше сохранить текущую настройку.",
    ],
}

SYSTEM_PROMPT = (
    "Выбери одно короткое обоснование к оценке сгибания колена и действию с седлом. "
    "Верни выбранную фразу из допустимых вариантов дословно. Само действие уже "
    "показано отдельно. Не добавляй выводы о комфорте и советы о пересъёмке."
)


def write_report(metrics, action):
    endpoint = os.environ.get("FIT_LLM_URL")
    if not endpoint:
        return None

    plan, _ = saddle_plan(metrics["knee_flexion_deg"])
    options = EXPLANATIONS[plan]
    schema = {
        "type": "object",
        "properties": {"analysis": {"type": "string", "enum": options}},
        "required": ["analysis"],
        "additionalProperties": False,
    }
    payload = {
        "model": "biked-fit",
        "temperature": 0,
        "max_tokens": 150,
        "response_format": {"type": "json_schema", "json_schema": {"name": "bike_fit", "schema": schema}},
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": json.dumps({
                "assessment": metrics["knee_flexion_assessment"],
                "planned_action": action,
                "options": options,
            }, ensure_ascii=False)},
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
    analysis = json.loads(raw)["analysis"]
    if analysis not in options:
        raise ValueError("Invalid bike-fit explanation")
    return analysis
