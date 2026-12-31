import Fluent
import Vapor

/// Explicit opt-in only. Never run a parliamentary sitting from a web request or a case worker.
func registerParliament(_ app: Application) throws {
    let clerk = FluentParliament(database: app.db)
    // The written record remains available in builds without the optional WebGL assets.
    let assets = app.directory.publicDirectory + "assets/parliament/3d/"
    let installed = ["player.js", "player.css"].allSatisfy { FileManager.default.isReadableFile(atPath: assets + $0) }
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
}
