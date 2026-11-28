import SwiftUI

struct SongCreditRowView: View {
    let person: SongCreditPerson

    var body: some View {
        if let artistID = person.artistID {
            NavigationLink(value: MusicRoute.artist(artistID)) {
                rowContent
            }
            .musicMatchedTransitionSource(for: MusicRoute.artist(artistID))
        } else {
            rowContent
        }
    }

    private var rowContent: some View {
        HStack(spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(person.role)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var avatar: some View {
        if let avatarURL = person.avatarURL {
            ArtworkImage(url: avatarURL, cornerRadius: 1_000)
                .frame(width: 40, height: 40)
        } else {
            ZStack {
                Circle()
                    .fill(Color.secondary.opacity(0.32))
                Text(person.monogram)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)
        }
    }
}
