# iOS 0.12.1: live local subtitle preview

The public checkout contains no lesson transcripts. Only source code and an empty resource-folder placeholder are tracked. For a personal build, copy authorized local SRT files (UTF-8, named by 11-character video ID) into `BebrisEnglish/PrivateSubtitles/`. The folder is a regular Xcode folder resource and is copied into the app bundle.

```bash
cd ~/dev/Bebris_english
mkdir -p BebrisEnglish/PrivateSubtitles
find "$HOME/dev/bebris_subtitles" -maxdepth 1 -type f -name '*.srt' -exec cp -n {} BebrisEnglish/PrivateSubtitles/ \;
git status --short
open BebrisEnglish.xcodeproj
```

The copy command skips existing files. To update a corrected SRT, replace that specific local copy manually and rebuild. Rebuild/install over the existing app using the same bundle identifier and signing team. To add files as they finish downloading, repeat the copy and rebuild. No Google Drive or Render requests are needed. Do not distribute personal builds containing third-party subtitle files without permission; use a clean checkout for public builds.

Open a catalog lesson, play or pause, and tap **Субтитры**. The app follows the actual published player position while the preview is open, shows the active or nearest cue and neighboring cues, and distinguishes gaps from active cues. Tap **Фиксировать**, **Ранее** or **Далее** to keep a manual selection; **К позиции** resumes following playback. Browsing does not seek, change the playback rate, or pause audio. Changing lessons closes the preview. With no downloaded audio, the preview shows the beginning. Missing or invalid SRT is handled without affecting playback.

Raw text is not corrected or paired into exercises; alignment with local audio/video (including Boosty) must be verified. Error marking, persistence, word selection and review are planned for later versions.

## Foundation-only tests

```bash
swiftc BebrisEnglish/LessonSubtitles.swift scripts/test_lesson_subtitles.swift -o /tmp/bebris-subtitle-tests
/tmp/bebris-subtitle-tests "$HOME/dev/bebris_subtitles/EJEKg2lkjW4.srt"
```
