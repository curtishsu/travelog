import SwiftUI

/// Tags with a remove button, a field to add more, and suggestions from earlier trips.
struct TagEditor: View {
    let prompt: String
    var prefix = ""
    @Binding var tags: [String]
    /// Text typed but not added yet. The parent adds it on save, so it isn't lost.
    @Binding var pending: String
    let suggestions: [String]
    @FocusState private var isFocused: Bool

    var body: some View {
        if !tags.isEmpty {
            FlowLayout {
                ForEach(tags, id: \.self) { tag in
                    Button { tags.removeAll { $0 == tag } } label: {
                        HStack(spacing: 4) {
                            Text(prefix + tag)
                            Image(systemName: "xmark").imageScale(.small).foregroundStyle(.secondary)
                        }
                        .tagStyle()
                    }
                    .accessibilityLabel("Remove \(tag)")
                }
            }
            .buttonStyle(.plain)
        }
        TextField(prompt, text: $pending)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($isFocused)
            .submitLabel(.done)
            .onSubmit {
                guard pending.nilIfBlank != nil else { return }
                Self.add(&pending, to: &tags)
                isFocused = true
            }
        if !matches.isEmpty {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(matches, id: \.self) { tag in
                        Button {
                            pending = tag
                            Self.add(&pending, to: &tags)
                        } label: {
                            Label(prefix + tag, systemImage: "plus").labelStyle(.titleAndIcon).tagStyle()
                        }
                        .accessibilityLabel("Add \(tag)")
                    }
                }
            }
            .buttonStyle(.plain)
            .scrollIndicators(.hidden)
        }
    }

    private var matches: [String] {
        let query = Limits.tag(pending)
        return Array(suggestions.lazy.filter { tag in
            !tags.contains(tag) && (query == nil || tag.localizedStandardContains(query ?? ""))
        }.prefix(8))
    }

    static func add(_ pending: inout String, to tags: inout [String]) {
        if let tag = Limits.tag(pending), !tags.contains(tag) { tags.append(tag) }
        pending = ""
    }
}

private extension View {
    func tagStyle() -> some View {
        font(.subheadline)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.tint.opacity(0.14), in: .capsule)
            .contentShape(.capsule)
    }
}

/// Lays views out in rows, starting a new row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(subviews, width: bounds.width).frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            // Very large text can be wider than the screen, so it wraps instead.
            let size = ideal.width > width ? subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: y + rowHeight))
    }
}
