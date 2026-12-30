#if canImport(UIKit)
import UIKit

/// The chat screen for UIKit apps: the website widget's chat in a WebView. Present it full
/// screen; the chat's close button calls `onClose`, or dismisses the controller without one.
///
/// Call `MedGANSupport.configure` first; otherwise the screen says the chat is not set up.
public final class SupportChatViewController: UIViewController {
    private let onClose: (() -> Void)?

    public init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("Use SupportChatViewController()")
    }

    override public func loadView() {
        let close = onClose ?? { [weak self] in self?.dismiss(animated: true) }
        let chat = ChatWebView(core: SupportCore.shared, onClose: close)
        let container = UIView()
        container.backgroundColor = .systemBackground
        chat.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(chat)
        // The page draws its own header; keep it clear of the status bar, and above the
        // keyboard (or the home indicator) so the chat's input stays visible.
        NSLayoutConstraint.activate([
            chat.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            chat.bottomAnchor.constraint(equalTo: container.keyboardLayoutGuide.topAnchor),
            chat.leadingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.leadingAnchor),
            chat.trailingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.trailingAnchor),
        ])
        view = container
    }
}
#endif
