# iOS 0.14: word-level mistake bookmarks

- Tap **Отметить ошибку** in the player while audio is loaded. A mark is immediately saved at the actual playback position, as in 0.13. The review sheet opens with frozen candidates from the local SRT. Audio/video playback continues as before; pause using the existing player controls before marking if desired.
- The sheet suggests a Russian prompt and a nearby English answer. Suggestions use timing and Latin/Cyrillic text, not semantic translation. Choose another Russian or English fragment from the menu if the suggestion is wrong. The full English fragment and selectable word chips are displayed separately. Choose one or more words and tap **Сохранить и продолжить**.
- **Разобрать позже**, closing the sheet, or missing subtitles leaves the original timestamp bookmark saved. Open **Мои ошибки** to refine it later. The same flow is available when marking a specific cue in the subtitle preview.
- Refined entries show selected words, Russian prompt (optional), original English text and the answer time. They retain the original bookmark UUID, date, playback time and cue snapshot. Choosing another English fragment resets word selection; edits update the same record.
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
