// Database.swift — the SQLite database: schema, migrations, queries and backups.
//
// File: ~/Library/Application Support/FloatingTodo/todos.sqlite
// Tables: todos (one row per task, notes included), lists, todo_tags (tag index),
//         focus_sessions (focus time from Floating Timer).

import Foundation
import SQLite3

struct DatabaseError: Error, CustomStringConvertible {
    let description: String
}

/// A small wrapper around SQLite's C API, which ships with macOS (no packages needed).
/// Every query is a prepared statement with values bound to `?` placeholders,
/// so task text is never pasted into the SQL itself.
final class TodoDB {
    private var db: OpaquePointer?

    // Tells SQLite to copy bound strings, because Swift frees its temporary C strings right away.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(db))
            sqlite3_close(db)
            db = nil
            throw DatabaseError(description: "Can't open \(path): \(message)")
        }
        sqlite3_busy_timeout(db, 3000)
        try execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;")
        try migrate()
    }

    deinit {
        sqlite3_close(db)
    }

    // MARK: Schema

    /// Schema changes go here, one `if version < N` step each. SQLite keeps a spare integer
    /// in the file header (`user_version`) that works well as a schema version number.
    private func migrate() throws {
        let version = try queryInt("PRAGMA user_version;")
        if version < 1 {
            try execute("""
                CREATE TABLE IF NOT EXISTS todos (
                    id           INTEGER PRIMARY KEY AUTOINCREMENT,
                    title        TEXT    NOT NULL,
                    done         INTEGER NOT NULL DEFAULT 0,
                    created_at   REAL    NOT NULL,
                    completed_at REAL
                );
                PRAGMA user_version = 1;
                """)
        }
        if version < 2 {
            // Notes, scheduling, lists and tags. Existing tasks keep everything they had.
            try transaction {
                try execute("""
                    CREATE TABLE IF NOT EXISTS lists (
                        id         INTEGER PRIMARY KEY AUTOINCREMENT,
                        name       TEXT NOT NULL,
                        created_at REAL NOT NULL
                    );
                    ALTER TABLE todos ADD COLUMN body TEXT NOT NULL DEFAULT '';
                    ALTER TABLE todos ADD COLUMN due_at REAL;
                    ALTER TABLE todos ADD COLUMN due_has_time INTEGER NOT NULL DEFAULT 0;
                    ALTER TABLE todos ADD COLUMN remind INTEGER NOT NULL DEFAULT 1;
                    ALTER TABLE todos ADD COLUMN list_id INTEGER REFERENCES lists(id) ON DELETE SET NULL;
                    CREATE TABLE IF NOT EXISTS todo_tags (
                        todo_id INTEGER NOT NULL REFERENCES todos(id) ON DELETE CASCADE,
                        tag     TEXT    NOT NULL,
                        PRIMARY KEY (todo_id, tag)
                    );
                    CREATE INDEX IF NOT EXISTS todo_tags_by_tag ON todo_tags(tag);
                    CREATE INDEX IF NOT EXISTS todos_by_due ON todos(due_at);
                    PRAGMA user_version = 2;
                    """)
            }
        }
        if version < 3 {
            // Focus sessions finished in Floating Timer, one row each.
            try transaction {
                try execute("""
                    CREATE TABLE IF NOT EXISTS focus_sessions (
                        id       INTEGER PRIMARY KEY AUTOINCREMENT,
                        todo_id  INTEGER NOT NULL REFERENCES todos(id) ON DELETE CASCADE,
                        ended_at REAL    NOT NULL,
                        minutes  INTEGER NOT NULL
                    );
                    CREATE INDEX IF NOT EXISTS focus_by_todo ON focus_sessions(todo_id);
                    PRAGMA user_version = 3;
                    """)
            }
        }
    }

    // MARK: Reading

    func fetchTodos() throws -> [Todo] {
        let sql = """
            SELECT id, title, body, done, created_at, completed_at, due_at, due_has_time, remind, list_id
            FROM todos;
            """
        return try query(sql) { stmt in TodoDB.makeTodo(stmt) }
    }

    /// Every (task id, tag) pair.
    func fetchTags() throws -> [(Int64, String)] {
        try query("SELECT todo_id, tag FROM todo_tags;") { stmt in
            (sqlite3_column_int64(stmt, 0), TodoDB.text(stmt, 1))
        }
    }

    func fetchLists() throws -> [TodoList] {
        try query("SELECT id, name FROM lists ORDER BY created_at, id;") { stmt in
            TodoList(id: sqlite3_column_int64(stmt, 0), name: TodoDB.text(stmt, 1))
        }
    }

    /// Per task: (task id, number of focus sessions, total minutes).
    func fetchFocusTotals() throws -> [(Int64, Int, Int)] {
        try query("SELECT todo_id, COUNT(*), COALESCE(SUM(minutes), 0) FROM focus_sessions GROUP BY todo_id;") { stmt in
            (sqlite3_column_int64(stmt, 0), Int(sqlite3_column_int64(stmt, 1)), Int(sqlite3_column_int64(stmt, 2)))
        }
    }

    private static func makeTodo(_ stmt: OpaquePointer) -> Todo {
        Todo(id: sqlite3_column_int64(stmt, 0),
             title: text(stmt, 1),
             body: text(stmt, 2),
             done: sqlite3_column_int(stmt, 3) != 0,
             createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
             completedAt: optionalDate(stmt, 5),
             dueAt: optionalDate(stmt, 6),
             dueHasTime: sqlite3_column_int(stmt, 7) != 0,
             remind: sqlite3_column_int(stmt, 8) != 0,
             listID: optionalInt(stmt, 9))
    }

    // MARK: Writing tasks

    func insertTodo(title: String, body: String, dueAt: Date?, hasTime: Bool, remind: Bool, listID: Int64?) throws -> Int64 {
        try run("""
            INSERT INTO todos (title, body, created_at, due_at, due_has_time, remind, list_id)
            VALUES (?, ?, ?, ?, ?, ?, ?);
            """,
            .text(title), .text(body), .real(Date().timeIntervalSince1970),
            .date(dueAt), .bool(hasTime), .bool(remind), .id(listID))
        return sqlite3_last_insert_rowid(db)
    }

    /// A task's focus sessions as (ended at, minutes), so Undo can put them back after a delete.
    func fetchFocusSessions(todoID: Int64) throws -> [(Double, Int)] {
        try query("SELECT ended_at, minutes FROM focus_sessions WHERE todo_id = ? ORDER BY ended_at;",
                  .integer(todoID)) { stmt in
            (sqlite3_column_double(stmt, 0), Int(sqlite3_column_int64(stmt, 1)))
        }
    }

    /// Puts a deleted task back exactly as it was (used by Undo).
    func restore(_ todo: Todo, focus: [(Double, Int)] = []) throws {
        try transaction {
            try run("""
                INSERT INTO todos (id, title, body, done, created_at, completed_at, due_at, due_has_time, remind, list_id)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                .integer(todo.id), .text(todo.title), .text(todo.body), .bool(todo.done),
                .real(todo.createdAt.timeIntervalSince1970), .date(todo.completedAt), .date(todo.dueAt),
                .bool(todo.dueHasTime), .bool(todo.remind), .id(todo.listID))
            try setTags(todo.id, todo.tags)
            for (endedAt, minutes) in focus {
                try run("INSERT INTO focus_sessions (todo_id, ended_at, minutes) VALUES (?, ?, ?);",
                        .integer(todo.id), .real(endedAt), .integer(Int64(minutes)))
            }
        }
    }

    func updateText(id: Int64, title: String, body: String) throws {
        try run("UPDATE todos SET title = ?, body = ? WHERE id = ?;", .text(title), .text(body), .integer(id))
    }

    func setDone(id: Int64, done: Bool) throws {
        let completedAt: Date? = done ? Date() : nil
        try run("UPDATE todos SET done = ?, completed_at = ? WHERE id = ?;",
                .bool(done), .date(completedAt), .integer(id))
    }

    func setDue(id: Int64, dueAt: Date?, hasTime: Bool, remind: Bool) throws {
        try run("UPDATE todos SET due_at = ?, due_has_time = ?, remind = ? WHERE id = ?;",
                .date(dueAt), .bool(hasTime), .bool(remind), .integer(id))
    }

    func setList(id: Int64, listID: Int64?) throws {
        try run("UPDATE todos SET list_id = ? WHERE id = ?;", .id(listID), .integer(id))
    }

    func delete(id: Int64) throws {
        try run("DELETE FROM todos WHERE id = ?;", .integer(id))
    }

    func deleteCompleted() throws {
        try run("DELETE FROM todos WHERE done = 1;")
    }

    /// Replaces a task's tags (they come from the #words in its text).
    func setTags(_ todoID: Int64, _ tags: [String]) throws {
        try transaction {
            try run("DELETE FROM todo_tags WHERE todo_id = ?;", .integer(todoID))
            for tag in tags {
                try run("INSERT OR IGNORE INTO todo_tags (todo_id, tag) VALUES (?, ?);", .integer(todoID), .text(tag))
            }
        }
    }

    func addFocusSession(todoID: Int64, minutes: Int) throws {
        try run("INSERT INTO focus_sessions (todo_id, ended_at, minutes) VALUES (?, ?, ?);",
                .integer(todoID), .real(Date().timeIntervalSince1970), .integer(Int64(minutes)))
    }

    // MARK: Writing lists

    func insertList(name: String) throws -> Int64 {
        try run("INSERT INTO lists (name, created_at) VALUES (?, ?);", .text(name), .real(Date().timeIntervalSince1970))
        return sqlite3_last_insert_rowid(db)
    }

    func renameList(id: Int64, name: String) throws {
        try run("UPDATE lists SET name = ? WHERE id = ?;", .text(name), .integer(id))
    }

    /// Deletes a list. Its tasks move to the Inbox (the foreign key sets list_id to NULL).
    func deleteList(id: Int64) throws {
        try run("DELETE FROM lists WHERE id = ?;", .integer(id))
    }

    // MARK: Backups

    /// Writes a consistent copy of the whole database to `path` (which must not exist yet).
    func backup(to path: String) throws {
        try run("VACUUM INTO ?;", .text(path))
    }

    // MARK: Helpers

    enum SQLValue {
        case integer(Int64)
        case real(Double)
        case text(String)
        case null

        static func bool(_ value: Bool) -> SQLValue {
            .integer(value ? 1 : 0)
        }

        static func date(_ value: Date?) -> SQLValue {
            if let value { return .real(value.timeIntervalSince1970) }
            return .null
        }

        static func id(_ value: Int64?) -> SQLValue {
            if let value { return .integer(value) }
            return .null
        }
    }

    /// Runs several statements as one unit: all of them happen, or none do.
    private func transaction(_ body: () throws -> Void) throws {
        if sqlite3_get_autocommit(db) == 0 {
            try body()   // already inside a transaction
            return
        }
        try execute("BEGIN IMMEDIATE;")
        do {
            try body()
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    /// Runs one or more statements that return no rows.
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw lastError() }
    }

    /// Runs one INSERT, UPDATE, DELETE or VACUUM with bound values.
    private func run(_ sql: String, _ values: SQLValue...) throws {
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw lastError() }
    }

    /// Runs a SELECT and turns each result row into a value.
    private func query<T>(_ sql: String, _ values: SQLValue..., row: (OpaquePointer) -> T) throws -> [T] {
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        var rows: [T] = []
        var result = sqlite3_step(stmt)
        while result == SQLITE_ROW {
            rows.append(row(stmt))
            result = sqlite3_step(stmt)
        }
        guard result == SQLITE_DONE else { throw lastError() }
        return rows
    }

    private func queryInt(_ sql: String) throws -> Int {
        try query(sql) { Int(sqlite3_column_int64($0, 0)) }.first ?? 0
    }

    private func prepare(_ sql: String, _ values: [SQLValue]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement else {
            throw lastError()
        }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)   // placeholders are numbered from 1
            switch value {
            case .integer(let number): sqlite3_bind_int64(stmt, index, number)
            case .real(let number):    sqlite3_bind_double(stmt, index, number)
            case .text(let string):    sqlite3_bind_text(stmt, index, string, -1, TodoDB.transient)
            case .null:                sqlite3_bind_null(stmt, index)
            }
        }
        return stmt
    }

    private func lastError() -> DatabaseError {
        DatabaseError(description: String(cString: sqlite3_errmsg(db)))
    }

    private static func text(_ stmt: OpaquePointer, _ column: Int32) -> String {
        guard let chars = sqlite3_column_text(stmt, column) else { return "" }
        return String(cString: chars)
    }

    private static func optionalDate(_ stmt: OpaquePointer, _ column: Int32) -> Date? {
        guard sqlite3_column_type(stmt, column) != SQLITE_NULL else { return nil }
        return Date(timeIntervalSince1970: sqlite3_column_double(stmt, column))
    }

    private static func optionalInt(_ stmt: OpaquePointer, _ column: Int32) -> Int64? {
        guard sqlite3_column_type(stmt, column) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(stmt, column)
    }
}
