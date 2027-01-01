import Fluent
import Vapor

// Check the complete cast once at startup. A partial asset build still serves written minutes.
private func galleryInstalled(in publicDirectory: String) -> Bool {
    let directory = publicDirectory + "assets/parliament/3d/"
    let files = FileManager.default
    let models = Parliamentarian.allCases.map { member in
        member.rawValue.lowercased().replacingOccurrences(of: " ", with: "-") + ".glb"
    }
    let required = ["player.js", "player.css", "minister.glb", "cymbalist.glb"] + models
    return required.allSatisfy { name in
        let path = directory + name
        guard files.isReadableFile(atPath: path), let attributes = try? files.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber else { return false }
        return size.intValue > 0
    }
}

// Match the launcher's opt-in without exposing connector discovery to HTTP.
private func narrationBucket(at root: URL) -> String? {
    let engine = root.appendingPathComponent("runtime/kokoro")
    let files = FileManager.default
    guard files.fileExists(atPath: engine.appendingPathComponent("ready").path),
          files.isExecutableFile(atPath: engine.appendingPathComponent("venv/bin/python").path) else { return nil }
    if let name = Environment.get("MUA_TIGRIS_BUCKET"), !name.isEmpty { return name }
    return try? String(contentsOf: engine.appendingPathComponent("bucket"), encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Explicit opt-in only. Never run a parliamentary sitting from a web request or a case worker.
@discardableResult
func registerParliament(_ app: Application) throws -> ReplayLinks {
    let clerk = FluentParliament(database: app.db)
    let root = URL(fileURLWithPath: app.directory.workingDirectory)
    let office = FluentRecordingOffice(database: app.db, narrationBucket: narrationBucket(at: root))
    let installed = galleryInstalled(in: app.directory.publicDirectory)
    try app.register(collection: ParliamentViewController(
        reader: clerk, treasury: FluentTreasury(database: app.db), hasPlayer: installed, recordings: office
    ))
    let command = ParliamentCommand { [client = app.http.client.shared] model in
        guard let discovery = Environment.get("MUA_SPRITE_DISCOVERY") else {
            throw ConnectorError.connectorUnavailable
        }
        let writer = try OpenRouterDebateWriter(model: model, gateway: SpriteGateway(discovery: discovery),
                                              transport: SpriteTransport(client: client))
        return ConveneParliament(clerk: clerk, writer: writer)
    }
    app.asyncCommands.use(command, as: "parliament")
    let renderer = KokoroRenderer(root: root, pool: app.threadPool)
    let recording = RecordParliamentCommand { [client = app.http.client.shared] in
        guard let bucket = Environment.get("MUA_TIGRIS_BUCKET"),
              let discovery = Environment.get("MUA_TIGRIS_DISCOVERY") else {
            throw ConnectorError.connectorUnavailable
        }
        let archive = try TigrisArchive(bucket: bucket, discovery: discovery, transport: SpriteTransport(client: client))
        return RecordParliament(office: office, renderer: renderer, archive: archive)
    }
    app.asyncCommands.use(recording, as: "record-parliament")
    // Written proceedings remain available even if the 3D assets are missing.
    return ReplayLinks(reader: clerk, playerInstalled: installed)
}
