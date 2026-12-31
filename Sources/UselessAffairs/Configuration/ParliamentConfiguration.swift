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

/// Explicit opt-in only. Never run a parliamentary sitting from a web request or a case worker.
@discardableResult
func registerParliament(_ app: Application) throws -> (any ParliamentaryReplayReader)? {
    let clerk = FluentParliament(database: app.db)
    let installed = galleryInstalled(in: app.directory.publicDirectory)
    try app.register(collection: ParliamentViewController(
        reader: clerk, treasury: FluentTreasury(database: app.db), hasPlayer: installed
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
    // Offer replay links only when the corresponding gallery route was installed.
    return installed ? clerk : nil
}
