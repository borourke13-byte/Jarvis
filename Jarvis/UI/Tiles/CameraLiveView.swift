import SwiftUI
import WebKit

/// Live video from a camera that only streams over WebRTC (such as Google
/// Nest). A small web view does the WebRTC part; Jarvis passes the
/// negotiation messages to and from the hub, the same way the hub's own
/// dashboard does (camera/webrtc/* in the hub's WebSocket API).
struct CameraLiveView: View {
    @Environment(HubStore.self) private var hub
    let entity: HubEntity

    var body: some View {
        LiveWebView(hub: hub, entityId: entity.entityId)
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel("\(entity.name) live video")
    }
}

@MainActor
final class LiveViewCoordinator: NSObject, WKScriptMessageHandler {
    let hub: HubStore
    let entityId: String
    weak var webView: WKWebView?

    private var subscriptionId: Int?
    private var sessionId: String?
    private var waitingCandidates: [JSONValue] = []

    init(hub: HubStore, entityId: String) {
        self.hub = hub
        self.entityId = entityId
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            Task { await start() }
        case "offer":
            if let sdp = body["sdp"] as? String {
                Task { await sendOffer(sdp) }
            }
        case "frame":
            if let text = body["data"] as? String,
               let comma = text.firstIndex(of: ","),
               let data = Data(base64Encoded: String(text[text.index(after: comma)...])) {
                CameraSnapshots.shared.save(data, for: entityId)
            }
        case "candidate":
            guard let raw = body["candidate"], let candidate = Self.json(raw) else { return }
            if let sessionId {
                Task { await sendCandidate(candidate, session: sessionId) }
            } else {
                waitingCandidates.append(candidate)
            }
        default:
            break
        }
    }

    private func start() async {
        do {
            let config = try await hub.request([
                "type": "camera/webrtc/get_client_config",
                "entity_id": .string(entityId),
            ])
            run("jarvis.start(\(Self.encode(config)))")
        } catch {
            fail("Live view isn't available: \(HubStore.describe(error))")
        }
    }

    private func sendOffer(_ sdp: String) async {
        do {
            subscriptionId = try await hub.subscribe([
                "type": "camera/webrtc/offer",
                "entity_id": .string(entityId),
                "offer": .string(sdp),
            ]) { [weak self] event in
                self?.handle(event)
            }
        } catch {
            fail("Live view didn't start: \(HubStore.describe(error))")
        }
    }

    private func handle(_ event: JSONValue) {
        switch event["type"]?.string {
        case "session":
            guard let id = event["session_id"]?.string else { return }
            sessionId = id
            let waiting = waitingCandidates
            waitingCandidates = []
            for candidate in waiting {
                Task { await sendCandidate(candidate, session: id) }
            }
        case "answer":
            run("jarvis.answer(\(Self.encode(event["answer"] ?? .null)))")
        case "candidate":
            run("jarvis.candidate(\(Self.encode(event["candidate"] ?? .null)))")
        case "error":
            fail("Live view stopped: \(event["message"]?.string ?? "the camera didn't answer")")
        default:
            break
        }
    }

    private func sendCandidate(_ candidate: JSONValue, session: String) async {
        _ = try? await hub.request([
            "type": "camera/webrtc/candidate",
            "entity_id": .string(entityId),
            "session_id": .string(session),
            "candidate": candidate,
        ])
    }

    func stop() {
        if let subscriptionId { hub.unsubscribe(subscriptionId) }
        subscriptionId = nil
        sessionId = nil
        run("jarvis.stop()")
    }

    private func fail(_ text: String) {
        run("jarvis.fail(\(Self.encode(.string(text))))")
    }

    private func run(_ script: String) {
        webView?.evaluateJavaScript(script, completionHandler: nil)
    }

    static func encode(_ value: JSONValue) -> String {
        guard let data = try? JSONEncoder().encode(value) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    static func json(_ any: Any) -> JSONValue? {
        guard JSONSerialization.isValidJSONObject(any),
              let data = try? JSONSerialization.data(withJSONObject: any) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    static func makeWebView(coordinator: LiveViewCoordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(coordinator, name: "jarvis")
        configuration.mediaTypesRequiringUserActionForPlayback = []
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        let webView = WKWebView(frame: .zero, configuration: configuration)
        #if os(iOS)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        #endif
        coordinator.webView = webView
        webView.loadHTMLString(liveViewPage, baseURL: URL(string: "https://jarvis.local/"))
        return webView
    }

    static func tearDown(_ webView: WKWebView, coordinator: LiveViewCoordinator) {
        coordinator.stop()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "jarvis")
    }
}

#if os(macOS)
struct LiveWebView: NSViewRepresentable {
    let hub: HubStore
    let entityId: String

    func makeCoordinator() -> LiveViewCoordinator { LiveViewCoordinator(hub: hub, entityId: entityId) }
    func makeNSView(context: Context) -> WKWebView { LiveViewCoordinator.makeWebView(coordinator: context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: LiveViewCoordinator) {
        LiveViewCoordinator.tearDown(view, coordinator: coordinator)
    }
}
#else
struct LiveWebView: UIViewRepresentable {
    let hub: HubStore
    let entityId: String

    func makeCoordinator() -> LiveViewCoordinator { LiveViewCoordinator(hub: hub, entityId: entityId) }
    func makeUIView(context: Context) -> WKWebView { LiveViewCoordinator.makeWebView(coordinator: context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: LiveViewCoordinator) {
        LiveViewCoordinator.tearDown(view, coordinator: coordinator)
    }
}
#endif

/// The page inside the web view. It mirrors the hub dashboard's WebRTC
/// player: receive-only audio and video, plus the data channel Nest needs.
private let liveViewPage = """
<!doctype html>
<html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<style>
html,body{margin:0;height:100%;background:#000;overflow:hidden}
video{width:100%;height:100%;object-fit:contain;background:#000}
#s{position:absolute;left:12px;bottom:10px;color:#fff;font:13px -apple-system,sans-serif;background:rgba(0,0,0,.55);padding:4px 10px;border-radius:10px}
</style></head>
<body><video id="v" autoplay playsinline muted></video><div id="s">Connecting…</div>
<script>
const post = m => window.webkit.messageHandlers.jarvis.postMessage(m);
const label = document.getElementById('s');
const status = t => { label.textContent = t; label.style.display = t ? 'block' : 'none'; };
let pc = null;
let grabber = null;
// Saves a picture every 10 seconds while the video plays, for the board tile.
const grab = () => {
  const v = document.getElementById('v');
  if (!v.videoWidth) return;
  const c = document.createElement('canvas');
  const scale = Math.min(1, 960 / v.videoWidth);
  c.width = Math.round(v.videoWidth * scale);
  c.height = Math.round(v.videoHeight * scale);
  c.getContext('2d').drawImage(v, 0, 0, c.width, c.height);
  try { post({type: 'frame', data: c.toDataURL('image/jpeg', 0.7)}); } catch (e) {}
};
window.jarvis = {
  async start(cfg) {
    try {
      pc = new RTCPeerConnection((cfg && cfg.configuration) || {});
      if (cfg && cfg.dataChannel) { pc.createDataChannel(cfg.dataChannel); }
      const stream = new MediaStream();
      const video = document.getElementById('v');
      video.srcObject = stream;
      pc.ontrack = e => { stream.addTrack(e.track); video.play().catch(() => {}); };
      pc.onicecandidate = e => {
        if (e.candidate && e.candidate.candidate) { post({type: 'candidate', candidate: e.candidate.toJSON()}); }
      };
      pc.oniceconnectionstatechange = () => {
        const s = pc ? pc.iceConnectionState : '';
        if (s === 'connected' || s === 'completed') {
          status('');
          if (!grabber) { setTimeout(grab, 2500); grabber = setInterval(grab, 10000); }
        }
        else if (s === 'failed') status('Live view failed');
        else if (s === 'disconnected') status('Connection lost');
      };
      pc.addTransceiver('audio', {direction: 'recvonly'});
      pc.addTransceiver('video', {direction: 'recvonly'});
      const offer = await pc.createOffer({offerToReceiveAudio: true, offerToReceiveVideo: true});
      await pc.setLocalDescription(offer);
      post({type: 'offer', sdp: offer.sdp});
    } catch (e) { status('Live view failed: ' + e.message); }
  },
  async answer(sdp) {
    try { await pc.setRemoteDescription({type: 'answer', sdp: sdp}); }
    catch (e) { status('Live view failed: ' + e.message); }
  },
  async candidate(c) {
    if (!pc || !c) return;
    try {
      const init = (c.sdpMid || c.sdpMLineIndex != null) ? c : {candidate: c.candidate, sdpMid: '0'};
      await pc.addIceCandidate(init);
    } catch (e) {}
  },
  fail(text) { status(text); },
  stop() { grab(); if (grabber) { clearInterval(grabber); grabber = null; } if (pc) { pc.close(); pc = null; } }
};
post({type: 'ready'});
</script></body></html>
"""

/// The last picture Jarvis saw from each live-only camera, kept on this
/// device so board tiles have something to show between live views.
@Observable
@MainActor
final class CameraSnapshots {
    static let shared = CameraSnapshots()

    private(set) var pictures: [String: Data] = [:]
    private(set) var takenAt: [String: Date] = [:]

    private let folder: URL? = {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let url = base.appendingPathComponent("Jarvis/CameraSnapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private init() {
        guard let folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        for file in files where file.pathExtension == "jpg" {
            let id = file.deletingPathExtension().lastPathComponent
            pictures[id] = try? Data(contentsOf: file)
            takenAt[id] = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
    }

    func save(_ data: Data, for entityId: String) {
        pictures[entityId] = data
        takenAt[entityId] = Date()
        if let folder {
            try? data.write(to: folder.appendingPathComponent("\(entityId).jpg"), options: .atomic)
        }
    }
}
