The task editor's title is a one-line text field, so a long title scrolls sideways and you only ever see part of it. While typing at the end of a long title you see only the last few words.

## Proposal

The title field wraps and grows downward, a line at a time, up to a cap. Past the cap it scrolls inside itself. The extra height comes out of the notes box, which never goes below its current minimum.

- Short titles look exactly as today (one line).
- Cap: 3 lines in the popover. (If the resizable window from #16 lands, 5 lines in its wide layouts.)
- Titles stay a single paragraph, as in Google Tasks: Return still saves and closes the editor, and a pasted line break becomes a space.

## Mockups

| Today | Proposed |
|---|---|
| <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/title-wrap-mockups/mock-1-light.png" width="300"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/title-wrap-mockups/mock-2-light.png" width="300"> |
| <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/title-wrap-mockups/mock-3-light.png" width="240"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/title-wrap-mockups/mock-4-light.png" width="240"> |

Top: the popover (320 pt). Bottom: a narrow 250 pt editor, where the cap of 3 lines kicks in and the box scrolls.

Happy to send a PR with tests if this sounds good.
