import Fluent
import Vapor

/// Explicit opt-in only. Never run a parliamentary sitting from a web request or a case worker.
func registerParliament(_ app: Application) throws {
    let clerk = FluentParliament(database: app.db)
    try app.register(collection: ParliamentViewController(reader: clerk))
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
