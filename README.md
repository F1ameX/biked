# Biked

Нативное приложение для велосипедистов. Клиент на Swift для iOS.

[Макеты Figma](https://www.figma.com/design/yL7remgh6rXPL2GrTbLnHZ/Biked---Design-System?node-id=26-1673) · [Сценарии](https://biked1.atlassian.net/wiki/spaces/TIMATI/pages/20643845/Use+Cases+Biked) · [Jira](https://biked1.atlassian.net/jira/software/projects/MOBT/boards/4)

При расхождениях приоритет у Figma. Размер эталонного экрана 402 × 874. Вкладки — Главная, Маршруты, Запись, Байкфит, Профиль. Для байкфиттинга нужны два видео педалирования (сбоку и спереди либо сзади), модель велосипеда и рост.

Локальная копия Design/Biked.fig исключена из Git.

## Разработка

[Проект iOS](ios/Biked.xcodeproj) · [Инструкция запуска](docs/SETUP.md) · [Проверенный прогресс и открытые задачи](docs/PROGRESS.md) · [Матрица сценариев](docs/TRACEABILITY.md)

Для локальной проверки серверных сценариев используйте `make integration`. Для симулятора клиента адрес API задаётся настройкой сборки `BIKED_API_URL`.
