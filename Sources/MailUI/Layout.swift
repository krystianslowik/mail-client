import Foundation
import MailCore

/// Window geometry in points, as measured in design/sidebar. The golden ratio sets the three
/// columns (panel : list : thread at 1280 wide); everything else is on a 4 and 8 grid.
public struct WindowLayout: Equatable, Sendable {
    public static let inset = 10.0, rail = 48.0, railGap = 4.0, gutter = 8.0, header = 56.0
    public static let row = 28.0, rowRadius = 8.0, rowGap = 2.0, padding = 8.0
    public static let slot = 40.0, slotRadius = 14.0, panelRadius = 16.0
    public static let panel = 229.0, list = 371.0
    public static let sidebar = rail + railGap + panel + gutter
    static let minCard = 720.0, minList = 320.0, maxList = 560.0, minThread = 400.0
    static let minPanel = 200.0, maxPanel = 340.0
    static let phi = (1 + 5.0.squareRoot()) / 2

    /// The window is too narrow for the sidebar as a column.
    public var narrow: Bool
    public var column: Bool
    public var cardX: Double
    public var cardWidth: Double
    /// List and thread do not fit side by side.
    public var compact: Bool
    public var listWidth: Double
    public var panelWidth: Double
    /// Rail, panel and the gaps, with the panel as wide as it is.
    public var sidebarWidth: Double { Self.sidebar - Self.panel + panelWidth }

    /// Whether the window is narrow does not depend on what was dragged: a divider cannot turn the
    /// sidebar into a drawer under the pointer. A dragged width gives way to a smaller window.
    public init(width: Double, sidebarVisible: Bool, panes: PaneWidths = PaneWidths()) {
        narrow = width - 2 * Self.inset - Self.sidebar < Self.minCard
        column = !narrow && sidebarVisible
        let room = width - 2 * Self.inset - (Self.sidebar - Self.panel) - Self.minCard
        panelWidth = column
            ? max(Self.minPanel, min(panes.panel ?? Self.panel, Self.maxPanel, room)) : Self.panel
        cardX = Self.inset + (column ? Self.sidebar - Self.panel + panelWidth : 0)
        cardWidth = max(0, width - cardX - Self.inset)
        compact = cardWidth < Self.minCard
        if let chosen = panes.list, !compact {
            listWidth = max(Self.minList, min(chosen, Self.maxList, cardWidth - Self.minThread)).rounded()
        } else {
            listWidth = min(Self.list, max(Self.minList, (cardWidth / (Self.phi * Self.phi)).rounded()))
        }
    }
}
