import UIKit
import WebKit

class ViewController: UIViewController, WKScriptMessageHandler {
    private var webView: WKWebView!
    private var statusBarHidden = false
    private lazy var voice = VoiceBridge { [weak self] js in
        DispatchQueue.main.async {
            self?.webView?.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    override var prefersStatusBarHidden: Bool { statusBarHidden }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let shim = """
        (function(){
          if (window.AndroidApp) return;
          function post(target, method, args){
            try { window.webkit.messageHandlers.tcq.postMessage({target: target, method: method, args: args || []}); } catch(e) {}
          }
          window.AndroidApp = {
            getVersionCode: function(){ return 999999; },
            setKeepScreenOn: function(on){ post("app", "setKeepScreenOn", [!!on]); },
            onEnterStage: function(){ post("app", "onEnterStage", []); },
            onExitStage: function(){ post("app", "onExitStage", []); },
            openExternal: function(url){ post("app", "openExternal", [String(url)]); }
          };
          window.AndroidVoice = {
            startListening: function(){ post("voice", "start", []); },
            stopListening: function(){ post("voice", "stop", []); }
          };
        })();
        """

        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(
            WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        config.userContentController.add(self, name: "tcq")
        config.allowsInlineMediaPlayback = true

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.backgroundColor = .black
        wv.isOpaque = false
        wv.scrollView.backgroundColor = .black
        wv.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            wv.topAnchor.constraint(equalTo: view.topAnchor),
            wv.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        webView = wv

        if let url = Bundle.main.url(forResource: "ti-ci-qi", withExtension: "html") {
            wv.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "tcq",
              let body = message.body as? [String: Any],
              let target = body["target"] as? String,
              let method = body["method"] as? String else { return }
        let args = body["args"] as? [Any] ?? []

        switch (target, method) {
        case ("app", "setKeepScreenOn"):
            let on = (args.first as? Bool) ?? false
            UIApplication.shared.isIdleTimerDisabled = on
        case ("app", "onEnterStage"):
            statusBarHidden = true
            setNeedsStatusBarAppearanceUpdate()
        case ("app", "onExitStage"):
            statusBarHidden = false
            setNeedsStatusBarAppearanceUpdate()
        case ("app", "openExternal"):
            if let s = args.first as? String, let url = URL(string: s) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        case ("voice", "start"):
            voice.start()
        case ("voice", "stop"):
            voice.stop()
        default:
            break
        }
    }
}
