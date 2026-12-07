# iOS 0.14.2: time-bound mistake selection and cancellation

Tap **Отметить ошибку** to save the actual player time and open the inline English-only editor. The original timestamp is frozen while playback continues. A second tap on the same button (**Отменить ошибку**) removes only that pending bookmark and closes the editor. **Разобрать позже** keeps the timestamp. Saving selected words updates the original record. Opening history or switching lessons closes the editor and retains the bookmark.

Automatic choices must overlap the actual playback time (start <= time < end). Explicitly chosen or previously saved fragments remain selectable. A gap or ambiguous overlapping subtitles has no automatic choice. Choose a nearby English fragment manually; options are sorted by distance to their intervals. Mixed-language cues can provide contiguous English fragments with the original cue timestamps. No guesses at new word times or semantic pairings. Raw SRT files are unchanged.

The matching logic is tested on real local SRT files. An SRT interval check does not verify its alignment with a different video/audio edition or the correctness of recognition. If the SRT is mistimed or missing a sentence, correct its timestamps against the actual media before replacing the local file. Do not silently shift an entire lesson based on one screenshot.

Playback controls, subtitle preview, signing, downloads and the archive format are unchanged. Existing marks remain available. No network calls or public subtitle data.

## Tests

```bash
swiftc -O BebrisEnglish/LessonSubtitles.swift BebrisEnglish/LessonMistakes.swift scripts/test_mistake_words.swift -o /tmp/bebris-word-tests
/tmp/bebris-word-tests
# Test every local SRT, without modifying any file:
 /tmp/bebris-word-tests "$HOME"/dev/bebris_subtitles/*.srt

swiftc BebrisEnglish/LessonSubtitles.swift BebrisEnglish/LessonMistakes.swift scripts/test_lesson_mistakes.swift -o /tmp/bebris-mistake-tests
/tmp/bebris-mistake-tests
```
