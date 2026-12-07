# iOS 0.14.1: inline English-only mistake editor

- Tap **Отметить ошибку** in the player while audio is loaded. A mark is immediately saved at the actual playback position, as in 0.13. The English-only editor expands immediately below the existing flag button, with frozen candidates from the local SRT; no modal opens from the player. Audio/video playback continues as before; pause using the existing player controls before marking if desired.
- The editor suggests a nearby English-only fragment, with no Russian prompt or translation pairing displayed. Suggestions still use timing rather than semantic understanding. Choose **Другое предложение** if needed, select one or more words and tap **Сохранить**. The editor collapses on save; the flag button is disabled while editing to prevent accidental duplicate marks.
- **Разобрать позже**, changing lessons, closing a history/subtitle review sheet, or missing subtitles leaves the original timestamp bookmark saved. Open **Мои ошибки** to refine it later. History and subtitle review sheets reuse the same English-only controls.
- Refined entries show selected words, English text and the answer time. Older stored Russian context is preserved but hidden in refined entries. They retain the original bookmark UUID, date, playback time and cue snapshot. Choosing another English fragment resets word selection; edits update the same record.
- Old 0.13 records decode without migration. The archive remains Application Support/Mistakes/marks-v1.json, with atomic writes and protection against overwriting corrupt data. Do not downgrade and write the archive using 0.13: it does not understand word details.
- No changes to player timing, layout, downloads, subtitle synchronization or public transcript data. No network calls. Subtitles are unverified and may contain errors or incomplete sentences. Manual correction and spaced repetition are not implemented.

Foundation tests:

```bash
swiftc BebrisEnglish/LessonSubtitles.swift BebrisEnglish/LessonMistakes.swift scripts/test_lesson_mistakes.swift -o /tmp/bebris-mistake-tests
/tmp/bebris-mistake-tests
swiftc BebrisEnglish/LessonSubtitles.swift BebrisEnglish/LessonMistakes.swift scripts/test_mistake_words.swift -o /tmp/bebris-word-tests
/tmp/bebris-word-tests
# Optional real local SRT regression:
 /tmp/bebris-word-tests "$HOME/dev/bebris_subtitles/EJEKg2lkjW4.srt"
```
