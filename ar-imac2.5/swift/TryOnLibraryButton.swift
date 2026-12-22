import SwiftUI

/// Opens the try-on library (AR-iMac 2.5.1): every finished try-on as one sheet, the customer's photos above the
/// try-on pictures. Sits beside the model pill and looks like it.
struct TryOnLibraryButton: View {
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            Text("Library").font(.ui(11, .bold)).lineLimit(1).fixedSize()
                .foregroundStyle(.white)
                .padding(.horizontal, 10).frame(height: 28)
                .background(Capsule().fill(Color(hex: 0x16161A, alpha: 0.78)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                .padding(.vertical, 8)          // 44 pt to tap
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Library")
        .accessibilityHint("Shows the try-ons you have made")
        .sheet(isPresented: $shown) { TryOnLibraryView() }
    }
}
