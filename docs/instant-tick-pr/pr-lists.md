Part of #71.

A clicked circle now ticks at once and the row keeps its place for half a second before it moves to Completed. A second click in that time undoes it, with the subtasks the first click completed.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/8a48e3061b64be46e83e09d5944cce1455a4f267/docs/pr-screenshots/instant-tick/tick-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/8a48e3061b64be46e83e09d5944cce1455a4f267/docs/pr-screenshots/instant-tick/tick-light.png" width="900" alt="A click ticks a task and its two subtasks at once; half a second later they move to Completed, or a second click opens all three again"></picture>

The pictures come from the demo lists, with a longer pause to take them.

## How it works

- The change is sent at once, as before. `TaskListContentView` only holds back the render that would move the row, and shows the new circles meanwhile.
- The open-task counts from #75 change on the click too, not after the pause.
- Another list, search, sort or open group ends the hold and shows at once.
- Clicks now say which state they want (`AppState.setTask(_:completed:in:)`) instead of "toggle". If Google has already refused a tick, undoing it does nothing, where a toggle would have completed the task.

## Tests

The full suite ran in a macOS virtual machine: 1,554 tests, 1,542 passed, 8 skipped. The 4 failures are the `StoreKitTipSellerTests`, which need a signed build. I also tried the click, the pause and the undo at normal speed, in light and dark.

One small flaw is left, and you may notice it when you try the half second: in 8 of 19 screen recordings the ticked rows were blank for one frame (about 25 ms) as they started to move. An earlier recording of main, before #62, showed it in 0 of 9. I tried two changes to how the rows reload and three to how the move starts. None cured it every time, so I left them out.

New `TaskCompletionSettleTests` cover the tick, the pause, undo with subtasks, undo while the first change is still being sent, undo after a refusal, and a search, which must not wait.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAurzErjRj5RxxLardebU
