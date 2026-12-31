Part of #71.

The widget's circle stayed empty until Google had answered. It now ticks on the click, and the task leaves the widget once Google has it, as before.

- The circle is a `Toggle(isOn:intent:)` instead of a `Button(intent:)`, so the system draws the tick itself while the intent runs.
- If completing fails, the widget reloads, which opens the circle again.
- What is sent to Google while online is unchanged.

A second commit fixes a wait I met while testing this offline. With Wi-Fi off, a task ticked in the widget could take about 7 seconds to leave, because the request went out over a connection still open from before and had to fail first. The widget now asks macOS whether there is a network at all. If there is none, the completion goes straight to the existing offline queue, and the list comes from the saved copy. When macOS isn't sure, or takes more than 0.3 seconds to answer, the request goes out as before.

## Tests

The twelve test classes around the widget, its offline queue, sign-in and the Keychain ran in a macOS virtual machine: 206 tests, 203 passed, 3 skipped. They include new ones for a known missing network. The shared code still builds for iOS. They don't cover the tick itself, which only shows in a signed widget on a real desktop. My fork's widget has worked this way since 23 December.

There is no undo in the widget. It shares no code with the lists PR, so the two can merge in any order (at most the changelog conflicts).

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAurzErjRj5RxxLardebU
