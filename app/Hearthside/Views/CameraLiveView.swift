import SwiftUI
import WebKit

/// Where a live camera view has got to.
enum CameraPhase: Equatable {
    case connecting, live
    case failed(String)
}

/// A camera's live picture, opened from the Security tab.
///
/// The Nest cameras only stream over WebRTC, and Home Assistant brokers the connection: the app
/// sends an offer over its Home Assistant socket and gets the camera's answer back. The video then
/// flows straight from the camera service to this device.
struct CameraLiveView: View {
    @Environment(HomeStore.self) private var store
    @Environment(\.screenLayout) private var layout
    let entityId: String
    let name: String

    @State private var phase: CameraPhase = .connecting
    @State private var isMuted = true

    @State private var recent: [ActivityItem] = []

    var body: some View {
        Group {
            if layout == .wide {
                // The iPhone Duo open, or an iPad: the picture left of the fold, what happened right of it.
                FoldSplit {
                    VStack(alignment: .leading, spacing: 14) {
                        CameraPicture(entityId: entityId, name: name, isMuted: isMuted, fills: true, phase: $phase)
                            .overlay(alignment: .top) { Rectangle().fill(Palette.border).frame(height: 1) }
                            .overlay(alignment: .bottom) { Rectangle().fill(Palette.border).frame(height: 1) }
                        soundButton.padding(.horizontal, 20)
                    }
                    .padding(.bottom, 20)
                } second: {
                    FoldPanel {
                        SectionHeading(title: "Recent")
                        CameraEventList(items: recent)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        CameraPicture(entityId: entityId, name: name, isMuted: isMuted, phase: $phase)
                            .overlay(alignment: .top) { Rectangle().fill(Palette.border).frame(height: 1) }
                            .overlay(alignment: .bottom) { Rectangle().fill(Palette.border).frame(height: 1) }
                            .padding(.horizontal, -20)

                        soundButton

                        SectionHeading(title: "Recent")
                        CameraEventList(items: recent)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
            }
        }
        .screenBackground()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: store.connection) { recent = await store.recentCameraEvents(entityId) }
    }

    private var soundButton: some View {
        Button {
            isMuted.toggle()
        } label: {
            Label(isMuted ? "Sound Off" : "Sound On",
                  systemImage: isMuted ? "speaker.slash" : "speaker.wave.2")
        }
        .buttonStyle(OutlineButtonStyle())
        // The demo picture has no sound.
        .disabled(store.isDemo || phase != .live)
    }
}

/// A camera's events, newest first: "Doorbell rang · 6:58 PM".
struct CameraEventList: View {
    let items: [ActivityItem]

    var body: some View {
        if items.isEmpty {
            Text("Nothing in the last day.")
                .font(.system(size: 14))
                .foregroundStyle(Palette.secondary)
                .padding(.vertical, 16)
                .card()
        } else {
            CardRows {
                ForEach(items) { item in
                    InfoRow(systemImage: item.systemImage, title: item.title, minHeight: 56) {
                        Text(item.date, format: .dateTime.hour().minute())
                            .font(Typeface.detail)
                            .foregroundStyle(Palette.secondary)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// A camera's live picture with its Live badge in the corner: the stream, or the demo picture in demo
/// mode. It keeps the picture's own shape, or with `fills` crops it to fill whatever space it is given
/// (a panel of the iPhone Duo's open screen, or the top half when it stands on a table).
struct CameraPicture: View {
    @Environment(HomeStore.self) private var store
    let entityId: String
    let name: String
    var isMuted = true
    var fills = false
    /// The edges the picture runs on to, under the bars, when it fills; the badge stays clear of them.
    var bleeds: Edge.Set = []
    @Binding var phase: CameraPhase
    /// Where the badge sits, from the top and leading corner.
    var badgeInsets = EdgeInsets(top: 12, leading: 20, bottom: 0, trailing: 0)

    /// Width over height of the picture, corrected once the first frame arrives.
    @State private var aspect: CGFloat = 16.0 / 9.0
    /// Changes to start the stream again from scratch.
    @State private var attempt = 0

    var body: some View {
        if fills {
            // An exactly picture-shaped frame, larger than the space and cropped to it, so the stream
            // (which keeps its shape inside its frame) fills it with no bars.
            Color.clear
                .overlay { picture.aspectRatio(aspect, contentMode: .fill) }
                .clipped()
                .ignoresSafeArea(edges: bleeds)
                .overlay(alignment: .topLeading) { statusBadge.padding(badgeInsets) }
        } else {
            ZStack(alignment: .topLeading) {
                picture
                    .aspectRatio(aspect, contentMode: .fit)
                    .animation(.smooth, value: aspect)
                statusBadge.padding(badgeInsets)
            }
        }
    }

    private var picture: some View {
        ZStack {
            Palette.tile
            if store.isDemo {
                DemoCameraFeed(name: name)
            } else {
                // Watching live also refreshes the picture on the camera's tile.
                CameraStreamView(entityId: entityId, isMuted: isMuted, phase: $phase, aspect: $aspect,
                                 onStill: { store.keepCameraStill($0, for: entityId) })
                    .id(attempt)
                overlay
            }
        }
    }

    @ViewBuilder private var overlay: some View {
        switch phase {
        case .live:
            EmptyView()
        case .connecting:
            VStack(spacing: 10) {
                ProgressView().tint(Palette.text)
                Text("Connecting to the camera…")
            }
            .font(Typeface.detail)
            .foregroundStyle(Palette.text)
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "video.slash").font(.title2)
                Text(message)
                    .font(Typeface.detail)
                    .multilineTextAlignment(.center)
                Button("Try Again") {
                    phase = .connecting
                    attempt += 1
                }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: 200)
            }
            .foregroundStyle(Palette.text)
            .padding()
        }
    }

    private var statusBadge: some View {
        let isLive = store.isDemo || phase == .live
        let title = store.isDemo ? "Demo picture" : (isLive ? "Live" : (phase == .connecting ? "Connecting" : "Not connected"))
        return Pill(title: title, dot: isLive && !store.isDemo ? Palette.alarm : Palette.secondary, filled: true)
    }
}

/// Stands in for a camera in demo mode: a moving sky with the time, so the screen is not empty.
struct DemoCameraFeed: View {
    let name: String

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.36), Color(red: 0.46, green: 0.52, blue: 0.62)],
                               startPoint: UnitPoint(x: 0.5 + 0.4 * cos(t / 4), y: 0),
                               endPoint: UnitPoint(x: 0.5 - 0.4 * cos(t / 4), y: 1))
                Image(systemName: "video.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    Text(context.date, format: .dateTime.hour().minute().second())
                        .monospacedDigit()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(12)
            }
        }
        .accessibilityLabel("Demo picture for \(name)")
    }
}

/// The live picture itself. A web view does the WebRTC work, since iOS has no built-in player for it;
/// the coordinator carries the connection messages between that page and Home Assistant.
///
/// With `onStill` set it also hands back a still picture, a moment after the stream starts playing.
/// The Security screen's tiles use that to take a photo without showing the stream.
struct CameraStreamView: UIViewRepresentable {
    @Environment(HomeStore.self) private var store
    let entityId: String
    let isMuted: Bool
    @Binding var phase: CameraPhase
    @Binding var aspect: CGFloat
    /// Called with a frame of the stream once it is playing. Returns whether the frame was worth
    /// keeping; if not (it was still black), another is taken.
    var onStill: ((UIImage) -> Bool)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(context.coordinator, name: "camera")
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        context.coordinator.store = store
        webView.loadHTMLString(Self.page, baseURL: nil)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        webView.evaluateJavaScript("window.setMuted && setMuted(\(isMuted))")
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "camera")
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: CameraStreamView
        weak var webView: WKWebView?
        var store: HomeStore?
        private var subscription: Int?
        private var sessionId: String?
        /// Our connection candidates found before Home Assistant has named the session.
        private var waitingCandidates: [[String: Any]] = []
        private var isStopped = false
        /// How many frames have been asked for; nil once a still has been kept.
        private var stillAttempts: Int? = 0

        init(_ parent: CameraStreamView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { await begin() }
        }

        /// Step 1: ask Home Assistant what the camera needs, then have the page make an offer.
        private func begin() async {
            guard let store, !isStopped else { return }
            do {
                let config = try await store.cameraClientConfig(parent.entityId)
                call("start", with: config)
            } catch {
                parent.phase = .failed(error.localizedDescription)
            }
        }

        /// Messages from the page.
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !isStopped, let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "offer":
                let sdp = body["sdp"] as? String ?? ""
                Task { await send(offer: sdp) }
            case "candidate":
                guard let candidate = body["candidate"] as? [String: Any] else { return }
                if let sessionId {
                    store?.sendCameraCandidate(parent.entityId, sessionId: sessionId, candidate: candidate)
                } else {
                    waitingCandidates.append(candidate)
                }
            case "playing":
                parent.phase = .live
                if let width = body["width"] as? Double, let height = body["height"] as? Double, width > 0, height > 0 {
                    parent.aspect = width / height
                }
                if stillAttempts == 0 { takeStill() }
            case "still":
                // The page sends the frame as a JPEG data URL.
                if let text = body["data"] as? String, let comma = text.firstIndex(of: ","),
                   let data = Data(base64Encoded: String(text[text.index(after: comma)...])),
                   let image = UIImage(data: data), parent.onStill?(image) == true {
                    stillAttempts = nil
                } else {
                    takeStill()
                }
            case "state":
                let state = body["state"] as? String
                if state == "failed" || state == "disconnected" {
                    parent.phase = .failed("The camera stream stopped.")
                }
            case "error":
                parent.phase = .failed(body["message"] as? String ?? "The camera stream could not start.")
            default:
                break
            }
        }

        /// Step 2: pass the page's offer to the camera through Home Assistant, and listen for the reply.
        private func send(offer: String) async {
            guard let store, !isStopped else { return }
            do {
                let id = try await store.startCameraStream(parent.entityId, offer: offer) { [weak self] event in
                    self?.receive(event)
                }
                if isStopped {
                    store.stopCameraStream(id)
                } else {
                    subscription = id
                }
            } catch {
                parent.phase = .failed(error.localizedDescription)
            }
        }

        /// Step 3: Home Assistant's replies. The answer goes to the page, which then starts playing.
        private func receive(_ event: [String: Any]) {
            guard !isStopped else { return }
            switch event["type"] as? String {
            case "session":
                sessionId = event["session_id"] as? String
                if let sessionId {
                    for candidate in waitingCandidates {
                        store?.sendCameraCandidate(parent.entityId, sessionId: sessionId, candidate: candidate)
                    }
                    waitingCandidates = []
                }
            case "answer":
                call("onAnswer", with: event["answer"] as? String ?? "")
            case "candidate":
                if let candidate = event["candidate"] { call("onCandidate", with: candidate) }
            case "error":
                parent.phase = .failed(event["message"] as? String ?? "Home Assistant could not start the stream.")
            default:
                break
            }
        }

        /// Asks the page for a frame, a second from now: the first frames of a stream are black or
        /// blocky. Gives up after a few goes.
        private func takeStill() {
            guard parent.onStill != nil, let attempts = stillAttempts, attempts < 4 else { return }
            stillAttempts = attempts + 1
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard let self, !self.isStopped, self.stillAttempts != nil else { return }
                self.askForStill()
            }
        }

        private func askForStill() {
            webView?.evaluateJavaScript("snapshot()")
        }

        /// Calls a function on the page with one JSON argument.
        private func call(_ function: String, with argument: Any) {
            guard let data = try? JSONSerialization.data(withJSONObject: [argument]),
                  let json = String(data: data, encoding: .utf8) else { return }
            webView?.evaluateJavaScript("\(function).apply(null, \(json))")
        }

        /// Ends the stream: closes the page's connection and tells Home Assistant the session is over.
        func stop() {
            isStopped = true
            webView?.evaluateJavaScript("stop()")
            if let subscription { store?.stopCameraStream(subscription) }
            subscription = nil
        }
    }

    /// The page inside the web view: one video element and the WebRTC connection that feeds it.
    private static let page = """
    <!doctype html>
    <html>
    <head>
    <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
    <style>
      html, body { margin: 0; height: 100%; background: #000; overflow: hidden; }
      video { width: 100%; height: 100%; object-fit: contain; background: #000; }
    </style>
    </head>
    <body>
    <video id="v" autoplay playsinline muted></video>
    <script>
    const post = m => window.webkit.messageHandlers.camera.postMessage(m);
    const video = document.getElementById('v');
    let pc = null;

    async function start(config) {
      try {
        pc = new RTCPeerConnection(config.configuration || {});
        // Nest cameras refuse an offer without a data channel, though nothing is sent on it.
        if (config.dataChannel) pc.createDataChannel(config.dataChannel);
        pc.addTransceiver('audio', { direction: 'recvonly' });
        pc.addTransceiver('video', { direction: 'recvonly' });
        const stream = new MediaStream();
        video.srcObject = stream;
        pc.ontrack = e => { stream.addTrack(e.track); video.play().catch(() => {}); };
        pc.onicecandidate = e => { if (e.candidate) post({ type: 'candidate', candidate: e.candidate.toJSON() }); };
        pc.onconnectionstatechange = () => post({ type: 'state', state: pc.connectionState });
        const offer = await pc.createOffer({ offerToReceiveAudio: true, offerToReceiveVideo: true });
        await pc.setLocalDescription(offer);
        post({ type: 'offer', sdp: offer.sdp });
      } catch (e) {
        post({ type: 'error', message: String((e && e.message) || e) });
      }
    }
    function onAnswer(sdp) {
      if (!pc) return;
      pc.setRemoteDescription({ type: 'answer', sdp }).catch(e => post({ type: 'error', message: String((e && e.message) || e) }));
    }
    function onCandidate(candidate) { if (pc) pc.addIceCandidate(candidate).catch(() => {}); }
    function setMuted(muted) { video.muted = muted; if (!muted) video.play().catch(() => {}); }
    function stop() { if (pc) { pc.close(); pc = null; } video.srcObject = null; }
    // The frame on screen as a JPEG, no more than 960 pixels on its longer side.
    function snapshot() {
      try {
        const w = video.videoWidth, h = video.videoHeight;
        if (!w || !h) { post({ type: 'still', data: null }); return; }
        const scale = Math.min(1, 960 / Math.max(w, h));
        const canvas = document.createElement('canvas');
        canvas.width = Math.round(w * scale);
        canvas.height = Math.round(h * scale);
        canvas.getContext('2d').drawImage(video, 0, 0, canvas.width, canvas.height);
        post({ type: 'still', data: canvas.toDataURL('image/jpeg', 0.8) });
      } catch (e) {
        post({ type: 'still', data: null });
      }
    }
    const playing = () => post({ type: 'playing', width: video.videoWidth, height: video.videoHeight });
    video.addEventListener('playing', playing);
    video.addEventListener('resize', playing);
    </script>
    </body>
    </html>
    """
}
