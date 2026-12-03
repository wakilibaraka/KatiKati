import SwiftUI

// Phase 37c — the optional 7th notch page: a short script under the camera. Long scripts and links live in
// the floating window (button at the right of the controls).

struct NotchTeleprompterPageView: View {
    @State private var presenter = UUID()
    let onHide: () -> Void

    var body: some View {
        TeleprompterView(presenter: presenter, compact: true, onHide: onHide)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(NotchDesignSpec.cardPadding)
            .background(
                RoundedRectangle(cornerRadius: NotchDesignSpec.cardCornerRadius, style: .continuous)
                    .fill(Color.white.opacity(NotchDesignSpec.cardFillOpacity))
            )
            .onAppear { TeleprompterModel.shared.present(presenter) }
            .onDisappear { TeleprompterModel.shared.dismiss(presenter) }
    }
}
