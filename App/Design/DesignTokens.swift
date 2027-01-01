import SwiftUI

// Shared, device-local preferences. Persist stable keys, not display names.
enum JournalAppearance: String, CaseIterable {
    case system, light, dark
    var title: String {
        switch self { case .system: "跟随系统"; case .light: "浅色"; case .dark: "深色" }
    }
    var scheme: ColorScheme? {
        switch self { case .system: nil; case .light: .light; case .dark: .dark }
    }
}

extension Color {
    static func adaptive(_ light: Int, _ dark: Int) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
        #endif
    }

    // Paper, navigation and text share a warm daylight and a softer slate night palette.
    static let canvas = adaptive(0xFCFBF7, 0x292D30)
    static let paper = adaptive(0xFFFFFF, 0x373C40)
    static let panel = adaptive(0xF3F2EB, 0x303538)
    static let ink = adaptive(0x242D29, 0xF6F6F3)
    static let quiet = adaptive(0x5E685F, 0xC4CDCE)
    static let hint = adaptive(0x707870, 0xB1BBBD)
    static let hairline = adaptive(0xE3E4DA, 0x505759)
    static let leaf = adaptive(0x2F6649, 0x9DE2BF)
    // Translucent states preserve the background of the surface they sit on.
    static let hover = leaf.opacity(0.085)
    static let pressed = leaf.opacity(0.15)
    static let selection = adaptive(0xE1EDDF, 0x395348)
    static let pine = adaptive(0x29543F, 0xA0E2BF)
    static let onPine = adaptive(0xFFFFFF, 0x143B2C)
    static let honey = adaptive(0xF8CE63, 0xFFD675)
    static let onHoney = adaptive(0x402F0C, 0x392A0B)
    static let sunshine = adaptive(0xCD880D, 0xFFD270)
    static let linkHover = adaptive(0x0A4630, 0xD4FFE4)
    static let destructive = adaptive(0xB43B32, 0xFF958B)
    static let caution = adaptive(0x964919, 0xFFB58B)
    static let cautionPanel = adaptive(0xFFF0DF, 0x553D31)
    static let softShadow = Color.black.opacity(0.04)
}

enum JournalStyle {
    static let hoverAnimation = Animation.easeOut(duration: 0.12)
    static let sheetInset: CGFloat = 20
    enum Space {
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let regular: CGFloat = 16
        static let large: CGFloat = 24
        static let section: CGFloat = 32
    }
    enum Radius {
        static let tool: CGFloat = 8
        static let row: CGFloat = 10
        static let button: CGFloat = 12
        static let card: CGFloat = 16
        static let editor: CGFloat = 20
    }
    enum TypeStyle {
        static let date = Font.system(size: 34, weight: .semibold, design: .serif)
        static let heading = Font.system(size: 25, weight: .semibold, design: .serif)
        static let sheetTitle = Font.system(size: 20, weight: .semibold)
        static let section = Font.system(size: 17, weight: .semibold)
        static let action = Font.system(size: 14, weight: .semibold)
        static let body = Font.system(size: 14)
        static let label = Font.system(size: 13, weight: .medium)
        static let caption = Font.system(size: 12, weight: .medium)
        static let count = Font.system(size: 12, weight: .semibold, design: .rounded)
    }
    struct CalendarMetrics {
        let diameter: CGFloat
        let rowHeight: CGFloat
        let fontSize: CGFloat
        static let marker: CGFloat = 3
        static let markerGap: CGFloat = 2

        #if os(macOS)
        static let inline = Self(diameter: 24, rowHeight: 32, fontSize: 13)
        static let popover = Self(diameter: 30, rowHeight: 38, fontSize: 14)
        static let schedule = Self(diameter: 28, rowHeight: 32, fontSize: 14)
        static let popoverWidth: CGFloat = 7 * 38
        #else
        static let inline = Self(diameter: 34, rowHeight: 44, fontSize: 15)
        static let popover = inline
        static let schedule = inline
        static let popoverWidth: CGFloat = 7 * 44
        #endif
    }

    enum Schedule {
        static let contentWidth: CGFloat = 7 * 42
        static let shortcutHeight: CGFloat = 44
        #if os(iOS)
        // Fit all six weeks above the fixed time and save rows. Keep the
        // scroll fallback for landscape and smaller available heights.
        static var sheetHeight: CGFloat {
            let chrome = Space.large + Space.small + tool + 3 * Space.medium
            let presets = shortcutHeight + 2 * Space.tight + Space.small
            let calendar = tool + Space.tight + Space.large + 6 * CalendarMetrics.schedule.rowHeight
            let footer = rowHeight + Space.small + actionHeight
            return chrome + presets + calendar + footer
        }
        #endif
    }

    enum Review {
        static let width: CGFloat = 472
        static let plotHeight: CGFloat = 64
        static let barWidth: CGFloat = 20
    }

    static let topicSplit: CGFloat = 640
    #if os(macOS)
    static let topicBrowserSplit: CGFloat = 496
    #else
    static let topicBrowserSplit = topicSplit
    #endif
    static let sidebar: CGFloat = 252
    static let sidebarLimits: ClosedRange<CGFloat> = 208...380
    static let sidebarHandle: CGFloat = 10
    static let sidebarInset: CGFloat = 12
    #if os(macOS)
    // Leave enough room for both panes of the topic browser at minimum window width.
    static let sidebarDetailMinimum = topicBrowserSplit + 2 * Space.regular
    static let sidebarTopicHeight: CGFloat = 31
    #else
    static let sidebarTopicHeight: CGFloat = 44
    #endif
    // Leave room above the rail for the Mac window controls.
    static let compactSidebar: CGFloat = 76
    static let compactRowHeight: CGFloat = 34
    static let compactRowSpacing: CGFloat = 3
    static let sidebarTop: CGFloat = 42
    static let menuChevron = Font.system(size: 10, weight: .semibold)
    static let roamWidth: CGFloat = 900
    static let readingWidth: CGFloat = 788
    static let writingWidth: CGFloat = 760
    static let panelWidth: CGFloat = 460
    static let editorSize: CGFloat = 17
    static let defaultWritingSize = 20
    static let writingSizes = 14...34
    #if os(macOS)
    static let gutter: CGFloat = 28
    static let windowInset: CGFloat = 40
    static let tool: CGFloat = 32
    static let actionHeight: CGFloat = 36
    static let rowHeight: CGFloat = 35
    static let fieldHeight: CGFloat = 38
    #else
    static let gutter: CGFloat = 16
    static let windowInset: CGFloat = 4
    static let tool: CGFloat = 36
    static let actionHeight: CGFloat = 40
    static let rowHeight: CGFloat = 46
    static let fieldHeight: CGFloat = 44
    #endif
}

enum JournalIcon {
    static let journal = "text.book.closed"
    static let compose = "square.and.pencil"
    static let mood = "face.smiling"
    static let tag = "number"
    static let link = "link"
    static let reference = "arrow.turn.down.right"
    static let backlink = "arrow.turn.up.left"
    static let graph = "point.3.connected.trianglepath.dotted"
    static let discovery = "safari"
    static let roam = "map"
    static let organizeAI = "sparkles"
    static let insights = "sparkle.magnifyingglass"
    static let starred = "star.fill"
    static let star = "star"
    static let unfiled = "tray"
    static let tasks = "checklist"
    static let review = "calendar.badge.clock"
    static let calendar = "calendar"
    static let clock = "clock"
    static let schedule = "calendar.badge.plus"
    static let trash = "trash"
    static let reset = "arrow.counterclockwise.circle"
    static let search = "magnifyingglass"
    static let clear = "xmark.circle.fill"
    static let close = "xmark"
    static let back = "chevron.left"
    static let forward = "chevron.right"
    static let expand = "chevron.down"
    static let sidebar = "sidebar.left"
    static let settings = "gearshape"
    static let appearance = "circle.lefthalf.filled"
    static let focus = "viewfinder"
    static let smaller = "minus"
    static let larger = "plus"
    static let add = "plus"
    static let option = "circle"
    static let checked = "checkmark.square.fill"
    static let unchecked = "square"
    static let format = "textformat"
    static let edit = "pencil"
    static let preview = "eye"
    static let shareCard = "square.and.arrow.up"
    static let mediaFolder = "photo.on.rectangle"
    static let keyboard = "keyboard.chevron.compact.down"
    static let more = "ellipsis"
    static let idea = "lightbulb"
    static let file = "doc.text"
    static let folder = "folder"
    static let database = "externaldrive"
    static let cloud = "icloud"
    static let history = "clock.arrow.circlepath"
    static let importFile = "square.and.arrow.down"
    static let exportFile = "square.and.arrow.up"
    static let databaseImport = "arrow.down.doc"
    static let databaseExport = "externaldrive.badge.plus"
    static let archive = "archivebox"
    static let refresh = "arrow.clockwise"
    static let rebuild = "arrow.triangle.2.circlepath"
    static let local = "internaldrive"
    static let cloudBackup = "icloud.fill"
    static let cloudAlert = "exclamationmark.icloud"
    static let cloudSync = "arrow.triangle.2.circlepath.icloud"
    static let removeTag = "tag.slash"
    static let key = "key"
    static let privacy = "lock"
    static let protected = "lock.fill"
    static let shuffle = "shuffle"
    static let organize = "sparkles"
    static let copy = "doc.on.doc"
    static let viewRecords = "arrow.up.right"
    static let openWindow = "arrow.up.right.square"
    static let filter = "line.3.horizontal.decrease"
    static let down = "arrow.down"
    static let up = "arrow.up"
    static let center = "scope"
    static let neighbor = "circle.dotted"
    static let warning = "exclamationmark.circle"
    static let success = "checkmark.circle.fill"
    static let circleCheck = "checkmark.circle"
    static let sunrise = "sun.horizon"
    static let sun = "sun.max"
    static let thought = "leaf"
    static let bold = "bold"
    static let italic = "italic"
    static let strike = "strikethrough"
    static let code = "chevron.left.forwardslash.chevron.right"
    static let heading = "textformat.size"
    static let quote = "text.quote"
    static let list = "list.bullet"
}

// The stored emoji stays compatible with existing Markdown, even if the picker is reordered.
enum JournalMood {
    static let all: [(emoji: String, name: String)] = [
        ("😄", "开心"), ("😌", "平静"), ("🥰", "感动"), ("🤔", "思考"), ("😔", "低落"), ("😤", "烦躁")
    ]
    static func label(_ emoji: String) -> String {
        all.first { $0.emoji == emoji }?.name ?? emoji
    }
}
