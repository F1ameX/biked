# Тест байкфита на Mac

`make fit-local` поднимает временный PostgreSQL, Go API, Python с YOLO11n Pose и llama.cpp с Qwen3-4B-Instruct-2507. Модель получает только числовые измерения и краткие наблюдения. Исходные видео остаются в локальном хранилище API.

## Комплекты

Скачанные файлы лежат в `.ml-models/samples/`. Положительный результат здесь означает, что материал проходит технические проверки и даёт отчёт. Поза и советы не сверены с профессиональным байкфитом. В каждой паре ролики происходят из разных съёмок. Такие пары подходят для проверки обработки двух файлов. Для проверки рекомендаций на человеке нужны два ракурса одного велосипедиста и одной настройки.

| Сценарий | Сбоку | Сзади | Ожидаемый результат |
|---|---|---|---|
| Положительный | `positive-side.mp4` ([OpenVelo, tes2](https://github.com/pgeedh/OpenVelo/blob/main/assets/examples/videos/tes2.mp4)) | `positive-rear.mp4` ([Pexels, 4367757](https://www.pexels.com/video/a-person-using-stationary-bike-4367757/)) | `completed` с измерениями YOLO и текстом Qwen |
| Негативный | `negative-side.mp4` ([OpenVelo, tes1](https://github.com/pgeedh/OpenVelo/blob/main/assets/examples/videos/tes1.mp4)) | `negative-rear.mp4` ([Pexels, 5913735](https://www.pexels.com/video/close-up-video-of-a-person-riding-a-fixie-bike-5913735/)) | `failed` с объяснением, что в заднем ролике недостаточно кадров с видимыми суставами |

Импортируйте клипы в открытый симулятор iPhone. Для любой пары в Biked выберите второй ракурс «Сзади».

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcrun simctl addmedia booted .ml-models/samples/*.mp4
```

Для автоматической проверки API из второго терминала:

```sh
python3 scripts/fit-smoke.py
```

Прогон регистрирует отдельного пользователя, загружает четыре файла и проверяет два итоговых статуса. При успехе дополнительно требует текст LLM. У видео и весов локальное хранилище вне Git.
