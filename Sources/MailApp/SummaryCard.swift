import AppKit
import MailUI

extension ThreadPaneView {
    func summaryCard(_ summary: Summary) -> any Sizing {
        let column = Column()
        column.insets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        column.add(Paragraph.make(summary.text ?? model.text.summarizing, size: 13,
                                  color: summary.text == nil ? Theme.ink2 : Theme.ink))
        return Boxed(column)
    }
}
