Long notes push the dates and subtasks off the screen in a task's details. As you suggested in #104, they now show about eight lines, then **Show More**. The order of the screen stays as it is, and so does the Mac app.

- Show More opens the notes and keeps them formatted. A tap in the notes opens them too, ready to type.
- They stay open until you close the task.
- Links and checkboxes work while the notes are cut.
- Notes only a little longer than that are not cut, so Show More always shows at least a few more lines.
- The height follows the text size.

This builds on #110, which changes the same screen, so its commit shows here too. The last commit is the new one.

**Tests:** all 235 iOS tests pass on an iPhone 17 simulator (iOS 27.2). Two are new: which notes are cut, and that the field tells when typing starts. They also pass on an 11-inch iPad Pro. I checked the screen on both, in light and dark, and at the largest text size.

**Screenshots:** cut, after Show More, and after a tap in the notes.

iPhone

<p>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/iphone-dark-1-cut-with-show-more.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/iphone-light-1-cut-with-show-more.png" width="250" alt="iPhone: long notes cut, with Show More"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/iphone-dark-2-after-show-more.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/iphone-light-2-after-show-more.png" width="250" alt="iPhone: after Show More"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/iphone-dark-3-after-tap-in-notes.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/iphone-light-3-after-tap-in-notes.png" width="250" alt="iPhone: after a tap in the notes"></picture>
</p>

iPad

<p>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/ipad-dark-1-cut-with-show-more.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/ipad-light-1-cut-with-show-more.png" width="270" alt="iPad: long notes cut, with Show More"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/ipad-dark-2-after-show-more.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/ipad-light-2-after-show-more.png" width="270" alt="iPad: after Show More"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/ipad-dark-3-after-tap-in-notes.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/ce30e5afbbc84a9f44e0dce11d9a394627b07edf/ipad-light-3-after-tap-in-notes.png" width="270" alt="iPad: after a tap in the notes"></picture>
</p>

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAurwuFxVG98zdiUHhvU3
