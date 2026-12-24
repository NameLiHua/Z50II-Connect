import SwiftUI

struct BulletHint: View {
    let number: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(number)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 18, height: 18)
                .background(Color.orange.opacity(0.2))
                .clipShape(Circle())
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct PlaceholderCard: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundColor(.orange)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
    }
}

struct InfoCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(10)
    }
}