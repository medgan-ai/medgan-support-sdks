#if canImport(UIKit)
import SwiftUI

/// The chat screen for SwiftUI: the website widget's chat in a WebView. Show it full screen
/// (for example in `.fullScreenCover` or `.sheet`). The chat's close button calls `onClose`;
/// without one it dismisses the presentation it is in.
///
/// Call `MedGANSupport.configure` first; otherwise the view says the chat is not set up.
public struct SupportChatView: UIViewRepresentable {
    private let onClose: (() -> Void)?

    public init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
    }

    public func makeUIView(context: Context) -> UIView {
        ChatWebView(core: SupportCore.shared, onClose: closeAction(context))
    }

    public func updateUIView(_ view: UIView, context: Context) {
        (view as? ChatWebView)?.onClose = closeAction(context)
    }

    private func closeAction(_ context: Context) -> () -> Void {
        if let onClose { return onClose }
        let dismiss = context.environment.dismiss
        return { dismiss() }
    }
}
#endif
