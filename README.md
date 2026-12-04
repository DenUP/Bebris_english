<div align="center">

<img src="BebrisEnglish/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="116" height="116" alt="Bebris English">

# Bebris English · Android

**Английский в твоём ритме.**<br>
Android-версия неофициального приложения по урокам Александра Бебриса.<br>
Слушай, смотри и продолжай обучение даже без интернета.

![Android](https://img.shields.io/badge/Android-8.0%2B-3DDC84?style=flat-square&logo=android)
![Java](https://img.shields.io/badge/Java-17-FF8A2A?style=flat-square)
[![License](https://img.shields.io/badge/License-MIT-FF8A2A?style=flat-square)](LICENSE)
![Version](https://img.shields.io/badge/Version-0.1-FF8A2A?style=flat-square)
![Offline](https://img.shields.io/badge/Offline-Audio%20%26%20Video-2EA44F?style=flat-square)

[![Stars](https://img.shields.io/github/stars/DenUP/Bebris_english?style=flat-square&logo=github&color=FF8A2A)](https://github.com/DenUP/Bebris_english/stargazers)
[![Last commit](https://img.shields.io/github/last-commit/DenUP/Bebris_english?style=flat-square&color=FF8A2A)](https://github.com/DenUP/Bebris_english/commits/master/)
[![Issues](https://img.shields.io/github/issues/DenUP/Bebris_english?style=flat-square&color=FF8A2A)](https://github.com/DenUP/Bebris_english/issues)

[APK](#получить-apk) · [Облако](#настройка-облака) · [Лицензия](#лицензия)

</div>

---

<p align="center">
  <img src="docs/images/audio.png" width="31%" alt="Аудиоплеер Bebris English на iPhone">
  <img src="docs/images/video.png" width="31%" alt="Видеорежим Bebris English на iPhone">
  <img src="docs/images/catalog.png" width="31%" alt="Каталог уроков Bebris English на iPhone">
</p>

<p align="center">
  <b>Аудиоплеер · Видеоуроки · Каталог</b><br>
  <sub>Скриншоты оригинальной iOS-версии — визуальный ориентир для Android, не скриншоты Android-сборки.</sub>
</p>

---

## Android — первая версия

Нативный порт на Java, Android SDK 26+ (Android 8.0). Общий каталог из 1033 уроков и тот же протокол облачного сервера, что в [iOS-ветке](https://github.com/DenUP/Bebris_english/tree/master).

Реализованы: каталог и поиск, текущий урок, локальное аудио, фоновой PlaybackService с MediaSession, уведомление управления, позиция по урокам, скорость, A–B, видео без звука с синхронизацией, отмена сетевой загрузки, импорт аудио, автоматическая загрузка аудио и видео по Wi-Fi. Скриншоты выше относятся к iOS. Android-сборка и поведение на физических устройствах требуют проверки; полной идентичности интерфейса и всех сценариев пока нет.

## Получить APK

Открой [GitHub Actions](https://github.com/DenUP/Bebris_english/actions), workflow **Android APK**, успешный запуск ветки android. В Artifacts скачай BebrisEnglish-Android-debug, распакуй ZIP, установи app-debug.apk. Это debug-сборка, не Google Play релиз. Повторные сборки с разными debug-подписями могут потребовать удаления предыдущей установки; для постоянного использования нужна собственная стабильная release-подпись.

Локальная сборка (JDK 17, Android SDK 35; Gradle 8.9 автоматически скачивается через Wrapper):
```bash
git clone -b android https://github.com/DenUP/Bebris_english.git
cd Bebris_english/android
./gradlew assembleDebug
```
APK: app/build/outputs/apk/debug/app-debug.apk. Можно также открыть папку android в Android Studio.

## Настройка облака

В приложении один раз укажи личный BEBRIS_BRIDGE_TOKEN в настройках. Адрес сервера встроен, ссылки на уроки вводить не нужно. Ключ не включён в APK и не отправляется в GitHub; приложение хранит его в приватных SharedPreferences (не в аппаратном хранилище), резервное копирование отключено. Для публичного использования потребуется отдельная система авторизации или собственный сервер. Не публикуй персональный ключ.

Облачное покрытие: 177 кандидатов Boosty из 1033 записей. Доступность всех уроков не гарантируется. Загрузка выполняется в открытом приложении, переход на другой урок или в фон отменяет передачу; сохранённое аудио работает в фоне. Запросы видео привязаны к активной Wi-Fi сети при начале загрузки; при её потере загрузка завершается ошибкой. Синхронизация iOS/Android между устройствами не реализована.

## Проверки перед стабильным релизом

- Сборка APK на CI, установка на Android 8–16.
- Аудио/видео нового урока, холодный старт Render, ошибки и отмена.
- Блокировка экрана, Bluetooth, звонки, фокус звука, управление из уведомления.
- A–B, скорость, перемотка и синхронизация видео.
- Повторная установка с постоянной подписью и сохранение данных.

## Лицензия

[MIT](LICENSE) для собственного кода проекта. Учебные материалы и сторонние объекты не лицензируются этим файлом. Используй только разрешённые записи.

[Документация iOS и сервера](docs/development-history.md) · [Основная ветка](https://github.com/DenUP/Bebris_english/tree/master)

### Windows / Android Studio

Открыть именно папку `android` как отдельный Gradle-проект (не корень репозитория). Для Windows: `gradlew.bat assembleDebug` из папки `android`. Выбрать Gradle JDK 17 (совместимый JDK, не ниже 17; для предсказуемости рекомендуем 17), установить SDK Platform 35. Gradle Wrapper взят из официального тега Gradle v8.9.0, дистрибутив проверяется по SHA-256. Файлы Wrapper лицензированы Apache-2.0, см. `android/gradle/LICENSE`.
