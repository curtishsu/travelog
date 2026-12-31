import SwiftUI

struct TagRow: View {
    let tags: [String]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { tag in
                    Text(tag)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.tint.opacity(0.14), in: .capsule)
                        .foregroundStyle(.tint)
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}
