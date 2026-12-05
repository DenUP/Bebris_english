# iOS 0.13: offline mistake bookmarks

- Tap **Отметить ошибку** in the player while audio is loaded. A mark is immediately saved at the actual playback position; playback continues. A matching raw subtitle cue is saved when available, otherwise the time alone is saved.
- In the subtitle preview, tap **Отметить этот фрагмент** on the desired cue. The playback position and selected cue interval are stored separately.
- Open **Мои ошибки** to inspect saved marks and delete an accidental mark after confirmation.
- Marks survive app restarts and installation of updates over the same app. They are stored in Application Support/Mistakes/marks-v1.json using atomic writes; an unreadable archive is not overwritten. Removing the app removes its local data.
- Marks are not proof of an incorrect answer or a verified transcript. Word selection, corrections, practice and export are separate future features.
- No network calls, public transcript data, or changes to playback layout or mechanics are required.

Foundation tests:

```bash
swiftc BebrisEnglish/LessonMistakes.swift scripts/test_lesson_mistakes.swift -o /tmp/bebris-mistake-tests
/tmp/bebris-mistake-tests
```
