import UIKit

// The PoC's iOS host, adapted from example/ios/App.swift: UIKit owns the
// window and the safe area, and GPUI draws the PoC's screen inside one view.

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = PocController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        gpui_ios_did_become_active(nil)
    }

    func applicationWillResignActive(_ application: UIApplication) {
        gpui_ios_will_resign_active(nil)
    }
}

/// UIKit owns this view's frame; GPUI owns only the content rendered inside it.
final class GPUIView: UIView {
    private var gpuiWindow: UnsafeMutableRawPointer?
    private var contentController: UIViewController?

    override init(frame: CGRect) {
        gpui_ios_set_embedded()
        gpui_ios_register_app()
        gpui_ios_run_demo()
        super.init(frame: frame)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    /// Since gpui 0.3.0, `cx.open_window` returns a `Task`: GPUI opens the
    /// window from the main queue after `gpui_ios_run_demo` returns, so
    /// `gpui_ios_get_window` is still null here. Try again on the next turns
    /// of the main queue until the window exists.
    func attach(to parent: UIViewController, attempt: Int = 0) {
        guard let window = gpui_ios_get_window(),
              let controller = gpui_ios_view_controller(window) else {
            guard attempt < 120 else { fatalError("GPUI did not open a window") }
            DispatchQueue.main.async { self.attach(to: parent, attempt: attempt + 1) }
            return
        }
        NSLog("gasho-poc: GPUI window attached after %d main-queue turn(s)", attempt)
        gpuiWindow = window
        let content = Unmanaged<UIViewController>.fromOpaque(controller).takeUnretainedValue()
        contentController = content
        parent.addChild(content)
        addSubview(content.view)
        content.didMove(toParent: parent)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let gpuiWindow, let content = contentController,
              bounds.width > 0, bounds.height > 0,
              content.view.frame != bounds else { return }
        // Publish the new geometry and its rendered content together, so that
        // Core Animation does not stretch the previous drawable.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.view.frame = bounds
        gpui_ios_layout_view(gpuiWindow)
        drawFrame()
        CATransaction.commit()
    }

    func drawFrame() {
        if let gpuiWindow { _ = gpui_ios_request_frame(gpuiWindow) }
    }
}

final class PocController: UIViewController {
    private var gpuiView: GPUIView!
    private var displayLink: CADisplayLink?

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .light
        view.backgroundColor = .systemBackground

        gpuiView = GPUIView(frame: .zero)
        gpuiView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(gpuiView)
        gpuiView.attach(to: self)

        NSLayoutConstraint.activate([
            gpuiView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            gpuiView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            gpuiView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            gpuiView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let link = CADisplayLink(target: self, selector: #selector(renderFrame))
        let maxFPS = Float(view.window?.windowScene?.screen.maximumFramesPerSecond ?? 120)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: maxFPS, preferred: maxFPS)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    override func viewWillDisappear(_ animated: Bool) {
        displayLink?.invalidate()
        displayLink = nil
        super.viewWillDisappear(animated)
    }

    @objc private func renderFrame() { gpuiView.drawFrame() }
}
