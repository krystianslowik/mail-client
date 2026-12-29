import MailCore

extension MailModel {
    /// While a divider is dragged: shown, not yet kept.
    public func resize(_ widths: PaneWidths) {
        guard widths != panes else { return }
        panes = widths
        onChange()
    }

    public func keepPanes() {
        attempt { try store.save(panes) }
    }
}
