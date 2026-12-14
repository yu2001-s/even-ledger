import CoreImage.CIFilterBuiltins
import SwiftUI

/// Creates an invite link and shows it as a QR code, ready to share.
struct InviteSheet: View {
    var group: LedgerGroup
    /// When set, whoever opens the link claims this placeholder.
    var memberId: String?

    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var invite: Invite?
    @State private var error: String?

    private var placeholderName: String? { memberId.flatMap { group.member($0)?.name } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 6) {
                        GroupBadge(emoji: group.emoji, size: 56)
                        Text(group.name).font(.title2.weight(.bold))
                        if let placeholderName {
                            Text("This link lets \(placeholderName) join and take over their spot.")
                                .multilineTextAlignment(.center)
                                .foregroundStyle(Theme.secondaryText)
                        } else {
                            Text("Anyone with this link can join the group.")
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }

                    ZStack {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(.white)
                        if let invite, let image = QRCode.image(for: invite.url.absoluteString) {
                            Image(uiImage: image)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .padding(22)
                                .accessibilityLabel("QR code for the invite link")
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(width: 250, height: 250)
                    .shadow(color: .black.opacity(0.08), radius: 16, y: 6)

                    if let invite {
                        Text(invite.url.absoluteString)
                            .font(.footnote.monospaced())
                            .foregroundStyle(Theme.secondaryText)
                            .textSelection(.enabled)
                            .multilineTextAlignment(.center)

                        HStack(spacing: 12) {
                            ShareLink(
                                item: invite.url,
                                subject: Text("Join \(group.name) on Even"),
                                message: Text("Join \(group.name) on Even to split expenses together.")
                            ) {
                                ProminentLabel(title: "Share link", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.glassProminent)
                            .tint(Theme.accent)
                            CopyButton(text: invite.url.absoluteString)
                                .foregroundStyle(Theme.text)
                                .buttonStyle(.glass)
                        }
                        .controlSize(.large)

                        Text("Expires \(invite.expiresAt.formatted(date: .abbreviated, time: .shortened)). People need Even from TestFlight to join.")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(24)
            }
            .foregroundStyle(Theme.text)
            .background(Theme.background)
            .navigationTitle(placeholderName == nil ? "Invite people" : "Invite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
            .task {
                guard invite == nil else { return }
                do { invite = try await ledger.createInvite(groupId: group.id, memberId: memberId) } catch {
                    self.error = error.localizedDescription
                }
            }
            .errorAlert($error)
        }
        .themedSheet()
    }
}

enum QRCode {
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
