import Fluent
import FluentSQLiteDriver

struct CreateDecreeSearch: AsyncMigration {
    private enum MigrationError: Error { case requiresSQL }

    func prepare(on database: any Database) async throws {
        try await database.transaction { db in
            guard let sql = db as? any SQLDatabase else { throw MigrationError.requiresSQL }
            // Keep only the index. The published snapshot remains the sole source of display text.
            try await sql.raw("""
                CREATE VIRTUAL TABLE decree_search USING fts5(
                    reference, title, body, content='', contentless_delete=1,
                    tokenize='unicode61 remove_diacritics 2'
                )
                """).run()

            // Match PublishedDecree's title-only fallback when the snapshot belongs to another case.
            // Use the same projection for existing records and future publications.
            let index: SQLQueryString = """
                INSERT INTO decree_search(rowid, reference, title, body)
                SELECT id, reference, title,
                    CASE WHEN reference = 'MUA-DEC-' || json_extract(content, '$.day') THEN
                        concat_ws(' ', json_extract(content, '$.decision'), json_extract(content, '$.reason'),
                            json_extract(content, '$.reply'), json_extract(content, '$.debate.thesis'),
                            json_extract(content, '$.debate.antithesis'), json_extract(content, '$.fictionalExhibit'))
                    END
                FROM published_decrees
                """
            try await sql.raw(index).run()
            try await sql.raw("""
                CREATE TRIGGER decree_search_insert AFTER INSERT ON published_decrees BEGIN
                    \(index) WHERE id = new.id;
                END
                """).run()
            try await sql.raw("""
                CREATE TRIGGER decree_search_update AFTER UPDATE ON published_decrees BEGIN
                    DELETE FROM decree_search WHERE rowid = old.id;
                    \(index) WHERE id = new.id;
                END
                """).run()
            try await sql.raw("""
                CREATE TRIGGER decree_search_delete AFTER DELETE ON published_decrees BEGIN
                    DELETE FROM decree_search WHERE rowid = old.id;
                END
                """).run()
        }
    }

    func revert(on database: any Database) async throws {
        try await database.transaction { db in
            guard let sql = db as? any SQLDatabase else { throw MigrationError.requiresSQL }
            try await sql.raw("DROP TRIGGER decree_search_insert").run()
            try await sql.raw("DROP TRIGGER decree_search_update").run()
            try await sql.raw("DROP TRIGGER decree_search_delete").run()
            try await sql.raw("DROP TABLE decree_search").run()
        }
    }
}
