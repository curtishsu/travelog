import SwiftUI

struct TripStory: Identifiable, Hashable {
    let paragraph: JournalParagraph
    let dayID: UUID
    let dayIndex: Int
    let place: String?
    var id: String { paragraph.id }
}

/// The trip's stories as cards. Tapping one goes to it in the journal.
struct StoriesRow: View {
    let stories: [TripStory]
    let onOpen: (TripStory) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(stories) { story in
                    Button { onOpen(story) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(story.paragraph.text).lineLimit(4).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Text(["Day \(story.dayIndex)", story.place].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows this story in the journal")
                    // Leaves the edge of the next card showing.
                    .containerRelativeFrame(.horizontal) { width, _ in stories.count > 1 ? width * 0.88 : width }
                }
            }
            .scrollTargetLayout()
            .fixedSize(horizontal: false, vertical: true)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
    }
}
