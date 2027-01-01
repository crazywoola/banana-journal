import SwiftUI

enum RoamSection: String, CaseIterable {
    case almanac = "年历", letter = "来信", filmroll = "相册", collections = "选集", sketch = "画笺"

    var icon: String {
        switch self {
        case .almanac: "calendar"
        case .letter: "envelope"
        case .filmroll: "photo.on.rectangle.angled"
        case .collections: "books.vertical"
        case .sketch: "pencil.tip"
        }
    }
}

struct RoamPage: View {
    @Binding var section: RoamSection
    let sketch: SketchSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: JournalStyle.Space.regular) {
            ViewThatFits(in: .horizontal) {
                tabs(showIcons: true)
                tabs(showIcons: false)
            }
            .padding(JournalStyle.Space.tight)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: JournalStyle.Radius.card))
            .accessibilityElement(children: .contain)
            Group {
                switch section {
                case .almanac: WritingAlmanac()
                case .letter: MemoryLetter()
                case .filmroll: JournalFilmRoll()
                case .collections: JournalCollections()
                case .sketch: JournalSketch(sketch: sketch)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func tabs(showIcons: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(RoamSection.allCases, id: \.self) { item in
                let selected = section == item
                Button {
                    section = item
                } label: {
                    HStack(spacing: JournalStyle.Space.small) {
                        if showIcons {
                            Image(systemName: item.icon).font(.system(size: 15, weight: .medium))
                                .accessibilityHidden(true)
                        }
                        Text(item.rawValue).font(.system(size: 14, weight: selected ? .semibold : .medium))
                    }
                    .fixedSize()
                    .foregroundStyle(selected ? Color.onPine : Color.quiet)
                    .frame(minWidth: showIcons ? 90 : 44, maxWidth: .infinity,
                           minHeight: JournalStyle.fieldHeight)
                    .background(selected ? Color.pine : Color.clear,
                                in: RoundedRectangle(cornerRadius: JournalStyle.Radius.tool))
                    .contentShape(Rectangle())
                }
                .buttonStyle(JournalActionStyle())
                .accessibilityLabel(item.rawValue)
                .accessibilityIdentifier("roam.\(String(describing: item))")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: section)
    }
}
