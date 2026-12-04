<div align="center">

<img src="BebrisEnglish/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="116" height="116" alt="Bebris English">

# Bebris English

**Английский в твоём ритме.**<br>
Неофициальное приложение для iPhone по урокам Александра Бебриса.<br>
Слушай, смотри и продолжай обучение даже без интернета.

[![iOS](https://img.shields.io/badge/iOS-16%2B-FF8A2A?style=flat-square&logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-Native-FF8A2A?style=flat-square&logo=swift&logoColor=white)](https://developer.apple.com/xcode/swiftui/)
![Version](https://img.shields.io/badge/Version-0.9-FF8A2A?style=flat-square)
![Offline](https://img.shields.io/badge/Offline-Audio%20%26%20Video-2EA44F?style=flat-square)

[![Stars](https://img.shields.io/github/stars/DenUP/Bebris_english?style=flat-square&logo=github&color=FF8A2A)](https://github.com/DenUP/Bebris_english/stargazers)
[![Last commit](https://img.shields.io/github/last-commit/DenUP/Bebris_english?style=flat-square&color=FF8A2A)](https://github.com/DenUP/Bebris_english/commits/master/)
[![Issues](https://img.shields.io/github/issues/DenUP/Bebris_english?style=flat-square&color=FF8A2A)](https://github.com/DenUP/Bebris_english/issues)

[Возможности](#возможности) · [Установка](#установка) · [Облачная загрузка](#облачная-загрузка) · [Планы](#планы)

</div>

---

<p align="center">
  <img src="docs/images/audio.png" width="31%" alt="Аудиоплеер Bebris English на iPhone">
  <img src="docs/images/video.png" width="31%" alt="Видеорежим Bebris English на iPhone">
  <img src="docs/images/catalog.png" width="31%" alt="Каталог уроков Bebris English на iPhone">
</p>

<p align="center">
  <b>Аудиоплеер · Видеоуроки · Каталог</b><br>
  <sub>Реальные скриншоты приложения на iPhone, оформленные в рамки устройств.</sub>
</p>

---

## О проекте

Bebris English создан для последовательного изучения английского языка по оранжевому плейлисту «Английский язык с нуля до автоматизма». Основной сценарий — занятия в дороге: можно слушать урок с заблокированным экраном, а при необходимости открыть видео, чтобы проверить написание слова или предложения.

Приложение запоминает выбранный урок и позицию воспроизведения. Уже сохранённые файлы доступны без подключения к серверу. Для новых уроков предусмотрена автоматическая загрузка через собственный облачный сервис, без необходимости постоянно держать MacBook включённым.

| Каталог | Облачные источники | Платформа |
| :---: | :---: | :---: |
| **1033 записи** | **177 сопоставлений Boosty** | **iOS 16+** |

> Проект находится в активной разработке. 177 сопоставлений — это ссылки на уроки из открытой части путеводителя автора, а не 177 индивидуально проверенных загрузок. Получение аудио и видео урока 5.2 через Render на iPhone подтверждено 4 декабря 2026 года.

## Возможности

<table>
<tr>
<td width="50%" valign="top">

**🎧 Фоновое аудио**<br>
Прослушивание с заблокированным экраном и системное управление воспроизведением.

**🎬 Аудио и видео**<br>
Переключение между звуком и изображением с сохранением позиции урока.

**📥 Офлайн-библиотека**<br>
Сохранение файлов на iPhone, импорт из «Файлов» и возможность удалить только видео.

**📚 Каталог уроков**<br>
1033 позиции оранжевого плейлиста, поиск по названию или номеру и переход к текущему уроку.

</td>
<td width="50%" valign="top">

**☁️ Автоматическая загрузка**<br>
Получение доступных уроков через личный сервер Render. Видео можно загружать по Wi-Fi.

**⏱️ Учебный плеер**<br>
Перемотка ±10 секунд, скорость 0.75–1.5× и повтор выбранного участка A–B.

**💾 Сохранение прогресса**<br>
Последний урок и позиция сохраняются на устройстве.

**🟠 Нативный интерфейс**<br>
SwiftUI, русский язык, системная светлая и тёмная темы, без рекламы.

</td>
</tr>
</table>

## Установка

Приложение пока устанавливается из исходного кода через Xcode; публикации в App Store и готового IPA нет.

**Необходимо:** Mac с совместимой версией Xcode, Apple Account и iPhone с iOS 16 или новее.

```bash
git clone https://github.com/DenUP/Bebris_english.git
cd Bebris_english
open BebrisEnglish.xcodeproj
```

1. В Xcode открой **Signing & Capabilities** цели BebrisEnglish.
2. Выбери свою Team и включи автоматическую подпись.
3. Подключи iPhone и выбери его как устройство запуска.
4. Нажми **⌘ + R**. При необходимости включи Developer Mode на iPhone.

Бесплатная подпись Personal Team обычно действует 7 дней. Для обновления подписи используй тот же идентификатор приложения; не удаляй приложение без необходимости, чтобы не потерять локальные уроки.

## Облачная загрузка

Для автоматического скачивания используется личный HTTPS-сервер. В текущей конфигурации Render получает разрешённые записи Boosty, извлекает AAC без перекодирования, если формат совместим, и выдаёт отдельное аудио и видео.

```mermaid
flowchart LR
    A["iPhone · Bebris English"] <-->|"HTTPS"| B["Render · Python / FFmpeg"]
    B --> C["Boosty · доступные уроки"]
    A --> D["Локальная библиотека"]
```

- Облачный режим не требует постоянно включённого MacBook.
- Настройка выполняется один раз при сборке; секрет хранится в локальном `Config/Private.xcconfig`, который исключён из Git.
- Для личного развёртывания предусмотрены Dockerfile и render.yaml. Бесплатный Render может засыпать и имеет ограничения ресурсов и трафика.
- Не все 1033 записи имеют облачный источник. Отсутствие источника не мешает прослушиванию уже сохранённых файлов.

[Подробная настройка сервера, локального режима и проверка загрузки →](docs/development-history.md)

## Технологии

| iOS | Сервер |
|---|---|
| Swift / SwiftUI | Python |
| AVFoundation | FFmpeg / ffprobe |
| MediaPlayer | yt-dlp |
| Локальное хранение файлов | Docker / Render |

## Планы

- [x] Офлайн-аудиоплеер и каталог из 1033 записей.
- [x] Видеорежим и синхронизация с аудио.
- [x] Отмена загрузки и отображение её этапов.
- [x] Облачная загрузка аудио и видео: подтверждена для урока 5.2.
- [x] Иконка приложения.
- [ ] Проверка остальных сопоставлений Boosty и расширение покрытия каталога.
- [ ] Пакетная загрузка следующих уроков.
- [ ] Синхронизированные субтитры или текст урока.
- [ ] Дополнительные проверки фонового воспроизведения и автономной работы.

## Источники и документация

- [Оранжевый плейлист на YouTube](https://www.youtube.com/playlist?list=PLD6SPjEPomaustGSgYNsn3V62BTQeH85X)
- [Путеводитель автора по оранжевому плейлисту](https://docs.google.com/document/d/13cWIhozezK_jl3dpVjojf6xhF1qDyVOmcN-yUApjZLo/edit)
- [Английский по плейлистам на Boosty](https://boosty.to/englishplaylists)
- [Техническая документация и история разработки](docs/development-history.md)

---

<div align="center">

**Учись каждый день, где бы ты ни был.**

<sub>Независимый учебный проект, не аффилированный с автором курса Александра Бебриса. Учебные аудио- и видеофайлы не распространяются в репозитории. Используй материалы только при наличии необходимых разрешений и с соблюдением условий источника.</sub>

</div>
