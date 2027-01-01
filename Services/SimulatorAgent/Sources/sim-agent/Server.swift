import Foundation
import Network

/// 127.0.0.1 だけで待つ WebSocket サーバー。つなぐのは Session Manager 1 つだけ（あとから来た接続が前の接続を置き換える）。
/// テキストのメッセージは JSON のコマンド・イベント、バイナリのメッセージは、1 バイト目が種類（0 = JPEG、1 = H.264）。
final class AgentServer {
    private let listener: NWListener
    private var connection: NWConnection?
    private var session: Session?
    private let queue = DispatchQueue(label: "agent.server")
    /// 準備は時間がかかるので別の列で行う。直列なので、同じ端末の準備が重ならない
    private let prepareQueue = DispatchQueue(label: "agent.prepare")
    /// 直前に準備した端末と、入れたアプリ。`start` で同じものを入れ直さないために使い、1 回使ったら捨てる
    private var prepared: (deviceName: String, appPath: String?)?

    init(port: UInt16) throws {
        let parameters = NWParameters.tcp
        let websocket = NWProtocolWebSocket.Options()
        websocket.autoReplyPing = true
        parameters.defaultProtocolStack.applicationProtocols.insert(websocket, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        listener = try NWListener(using: parameters)
    }

    func start() {
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                FileHandle.standardError.write(Data("待ち受けに失敗: \(error)\n".utf8))
                exit(1)
            }
            if case .ready = state, let port = self.listener.port {
                print("sim-agent: ws://127.0.0.1:\(port.rawValue)")
                fflush(stdout)
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.queue.async { self?.accept(connection) }
        }
        listener.start(queue: queue)
    }

    private func accept(_ new: NWConnection) {
        connection?.cancel()
        endSession()
        connection = new
        new.stateUpdateHandler = { [weak self, weak new] state in
            guard let self, let new else { return }
            switch state {
            case .failed, .cancelled:
                self.queue.async {
                    if self.connection === new {
                        self.connection = nil
                        self.endSession()
                    }
                }
            default: break
            }
        }
        new.start(queue: queue)
        receive(on: new)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self, weak connection] data, context, _, error in
            guard let self, let connection else { return }
            if error != nil { return }
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            if metadata?.opcode == .close { return }
            if let data, metadata?.opcode == .text,
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                self.queue.async { self.handle(object, on: connection) }
            }
            self.receive(on: connection)
        }
    }

    private func handle(_ message: [String: Any], on connection: NWConnection) {
        guard self.connection === connection, let type = message["type"] as? String else { return }
        switch type {
        case "prepare":
            guard let requestID = message["requestId"] as? String, let deviceName = message["deviceName"] as? String else { return }
            let deviceType = message["deviceType"] as? String
            let appPath = message["appPath"] as? String
            endSession()
            prepared = nil
            prepareQueue.async { [weak self] in
                let result = Result { try DevicePreparer.prepare(deviceName: deviceName, deviceType: deviceType, appPath: appPath) }
                self?.queue.async {
                    // つなぎ直されていたら、この結果は使わない（新しい接続が準備をやり直す）
                    guard let self, self.connection === connection else { return }
                    switch result {
                    case .success(let udid):
                        self.prepared = (deviceName, appPath)
                        self.send(.json(["type": "prepared", "requestId": requestID, "udid": udid]), on: connection)
                    case .failure(let error):
                        self.send(.json(["type": "prepareFailed", "requestId": requestID, "message": "\(error)"]), on: connection)
                    }
                }
            }
        case "start":
            endSession()
            var options = Session.Options()
            options.deviceName = message["deviceName"] as? String
            options.deviceType = message["deviceType"] as? String
            options.appPath = message["appPath"] as? String
            options.bundleID = message["bundleId"] as? String
            options.appInstalled = prepared.map { $0.deviceName == options.deviceName && $0.appPath == options.appPath } ?? false
            prepared = nil
            if let value = message["maxLongSide"] as? Int { options.frames.maxLongSide = value }
            if let value = message["quality"] as? Double { options.frames.quality = value }
            if let value = message["fps"] as? Int { options.frames.fps = value }
            let session = Session(options: options) { [weak self] outgoing in self?.send(outgoing, on: connection) }
            self.session = session
            DispatchQueue.global().async { [weak self] in
                do {
                    try session.start()
                    self?.send(.json(["type": "ready", "udid": session.udid]), on: connection)
                } catch {
                    self?.send(.json(["type": "error", "message": "\(error)", "fatal": true]), on: connection)
                }
            }
        case "stop":
            endSession()
            send(.json(["type": "stopped"]), on: connection)
        case "video":
            session?.setVideo(message["enabled"] as? Bool ?? false)
        case "keyframe":
            session?.requestKeyframe()
        case "ping":
            send(.json(["type": "pong"]), on: connection)
        default:
            session?.handleInput(message)
        }
    }

    private func endSession() {
        session?.stop()
        session = nil
    }

    /// 送る中身。読む側は Services/SessionManager/src/hosts/frames.ts
    static func encode(_ outgoing: Session.Outgoing) -> (data: Data, opcode: NWProtocolWebSocket.Opcode)? {
        switch outgoing {
        case .json(let object):
            guard let encoded = try? JSONSerialization.data(withJSONObject: object) else { return nil }
            return (encoded, .text)
        case .frame(let bytes):
            return (Data([0]) + bytes, .binary)
        case .video(let frame):
            var header = Data([1, frame.isKeyframe ? 1 : 0])
            var milliseconds = frame.timestampMs.bigEndian
            withUnsafeBytes(of: &milliseconds) { header.append(contentsOf: $0) }
            return (header + frame.data, .binary)
        }
    }

    private func send(_ outgoing: Session.Outgoing, on connection: NWConnection) {
        guard let (data, opcode) = Self.encode(outgoing) else { return }
        let metadata = NWProtocolWebSocket.Metadata(opcode: opcode)
        let context = NWConnection.ContentContext(identifier: "message", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }
}
