# Links in a report

## Insert a link

Select words in one paragraph and press **Command+K** on Mac or **Ctrl+K** on Windows and Linux. You can also place the caret between words to insert new text. Choose one destination.

- **Web or email** accepts an HTTP or HTTPS address, a host such as `example.org/report`, or an email address such as `office@example.org`. Folio supplies `https://` or `mailto:` for plain addresses.
- **Place in this document** lets you pick a heading or a bookmark. The first link to an unmarked heading creates a hidden bookmark on that heading. Undo reverses that step together with the link. A destination below the label moves with changes in the label's length.

Enter an optional **ScreenTip** of up to 255 characters. Hover over the link to see that note, the destination and the key to follow it. Hovering never opens the destination. The text and destination are separate. Changing the note or URL alone preserves the formatting of each run in the label.

## Follow or change a link

With the caret on the link, press **Option+Return** on Mac or **Alt+Enter** on Windows and Linux. Or hold **Command** or **Ctrl** and click. An internal link selects its destination. Web and email links go to the system's default application. If the bookmark was deleted, Folio reports that it cannot find it. A blocked address such as a file path never goes to a handler.

Press **Command+K** or **Ctrl+K** inside the label to edit the entire link. **Remove link** keeps the text. Right-clicking in the body offers **Open link**, **Edit link** and **Remove link**. A click inside selected text preserves the selection. A click outside retargets the menu. If a different edit or selection overtakes the dialog, Folio leaves the draft open and explains what changed.

## Table cells, headers and footers

Click the cell or edit the header or footer. In its draft, select words and use the link button or the same keyboard shortcut. **Apply** saves the draft. **Cancel** leaves the parent document alone. A draft can point at a bookmark or a heading that already has a bookmark. Create a new destination in the body first. Follow an internal link after closing the draft. A modifier-click on the linked words in a table on the page follows the link. A normal click edits the cell.

## Exchange and limits

DOCX stores the optional note in `w:tooltip`. Internal links use `w:anchor`. External links use a relationship in their own story. When a hyperlink has both an external relationship and a destination anchor, the address keeps the fragment. Removing or editing the last use of an external hyperlink drops its obsolete relationship on export. An image or a shared reference keeps its own relationship. HTML copy carries a safe external link and its title. Plain text carries only the label.

Folio restricts navigation to the schemes above. A displayed address can still lead to a different page through a redirect. Review the destination before opening it. Links spanning paragraphs or objects, links to other local files, and launching external handlers from an actual Mac still need separate checks. The [Mac exercise](NATIVE_CHECKS_2026-12.md#document-links) uses local heading jumps. Automated tests substitute an external handler to check dispatch without visiting sites or sending mail. Desktop Word comparison remains open.
