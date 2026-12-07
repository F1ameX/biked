# Окружение

Для разработки нужны Go, PostgreSQL, protoc, Python и Node.js для извлечения исходных материалов Figma. Полный Xcode и iOS Simulator нужны для сборки приложения на отдельном Mac. Для фоновых сценариев используйте iPhone с разрешением геолокации. Локальная копия Design/Biked.fig исключена из Git.

## Сервисы

Из корня выполните:

```sh
make configure
make model
make up
```

Первая команда создаёт локальный .env со случайными ключами, сохраняя уже существующий файл. Вторая скачивает официальные веса yolo11n-pose и проверяет SHA-256. Compose поднимает PostgreSQL, применяет версионные миграции и запускает Gateway, Auth, Application и Python gRPC. На хост опубликован только 127.0.0.1:8080. Актуальный контракт доступен по /api/v1/openapi.json. Для построения маршрутов заполните VALHALLA_URL адресом Valhalla с велографом и высотами, GEOCODER_URL — адресом Nominatim. Оба адреса должны быть доступны контейнеру app. Compose локально не запускался.

## Проверки

```sh
make test
make integration
```

Интеграционный тест требует Go 1.26+, Python 3, curl, openssl и исполняемые файлы PostgreSQL в PATH. Он создаёт временный кластер с отдельными портами на loopback, дважды запускает миграции, поднимает три сервиса и удаляет тестовое окружение после завершения.

## iOS

### Быстрый запуск на Mac без Docker

Установите Go 1.26+ и PostgreSQL 17, если их ещё нет. Для установки через Homebrew:

```sh
brew install go postgresql@17
export PATH="$(brew --prefix postgresql@17)/bin:$PATH"
make local
```

Дождитесь строки `Biked API готов` и оставьте этот терминал открытым. В Xcode откройте `ios/Biked.xcodeproj`, выберите схему **Biked** и симулятор **iPhone 17**, затем нажмите **⌘R**. В приложении нажмите «Создать аккаунт». Этот запуск поднимает временную БД, которая удаляется при остановке сервера через **Ctrl+C**. Для построения дорог задайте `VALHALLA_URL` перед `make local`. Для фактического анализа двух видео используйте полный запуск сервисов через Compose и `make model`.


Откройте ios/Biked.xcodeproj в полном Xcode, выберите общую схему Biked и симулятор iPhone с iOS 17 или новее. Тест регистрации создаёт отдельную учётную запись в запущенном тестовом API. BIKED_API_URL по умолчанию указывает на http://localhost:8080/api/v1 для симулятора на том же Mac. На телефоне задайте адрес доступного HTTPS Gateway в настройках сборки и PUBLIC_URL того же сервера в .env. Для устройства укажите свою команду подписи. Запустите Test в схеме Biked. Отдельные тесты журнала доступны через make ios-test в окружении с XCTest.

Для продолжения сначала проверьте сборку iOS, вход и вкладки, затем фоновую запись, повторную синхронизацию, результат двух видео и сравнение экранов с исходной Figma.

Если активны только Command Line Tools, для сборки и тестов укажите полный Xcode через `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Для проверки дорожного маршрута со своего компьютера нужен явный `VALHALLA_URL`. Без него сервис возвращает `503 ROUTING_UNAVAILABLE`.

### Байкфит на Mac с локальной LLM

```sh
export PATH="$(brew --prefix postgresql@17)/bin:$PATH"
make fit-setup
make fit-local
```

Нужны Go 1.26+, PostgreSQL 17, Homebrew и uv. Подготовка устанавливает Python-зависимости и llama.cpp и проверяет контрольные суммы весов YOLO11n Pose и Qwen3-4B-Instruct-2507 Q4_K_M. Вес Qwen занимает около 2,5 ГБ. `make fit-local` запускает оба анализатора, API и временный PostgreSQL на loopback. Откройте Biked в симуляторе после сообщения «Байкфит: YOLO и локальная Qwen готовы». Сценарии и файлы для проверки описаны в [BIKE_FIT_TEST.md](BIKE_FIT_TEST.md).

Если уже занят 8080, можно поднять отдельный стек командой `BIKED_LOCAL_PORT=18080 make fit-local` и задать для сборки iOS `BIKED_API_URL=http://localhost:18080/api/v1`.
