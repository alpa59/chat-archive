using Microsoft.Data.Sqlite;

namespace ChatArchive.Core;

/// Every failure becomes Unreadable with SQLite's code and nothing else. Values are $1, $2 and so on.
public sealed class SqliteFile : IDisposable
{
    readonly SqliteConnection connection;
    /// Prepared statements by SQL text. One in use is taken out, so nested use of the same SQL is safe.
    readonly Dictionary<string, SqliteCommand> idle = [];

    public SqliteFile(string path)
    {
        // Without pooling the file is released on Dispose. Windows cannot delete a file that is still open.
        connection = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = path, Pooling = false }.ToString());
        try { connection.Open(); }
        catch (SqliteException error)
        {
            connection.Dispose();
            throw ImportException.Unreadable(error.SqliteErrorCode);
        }
    }

    public void Execute(string sql, params object?[] values) => Query(sql, _ => { }, values);

    public void Query(string sql, Action<SqliteDataReader> row, params object?[] values)
    {
        if (!idle.Remove(sql, out var command))
        {
            command = connection.CreateCommand();
            command.CommandText = sql;
        }
        try
        {
            for (var i = 0; i < values.Length; i++)
            {
                if (i == command.Parameters.Count) command.Parameters.Add(new SqliteParameter { ParameterName = "$" + (i + 1) });
                command.Parameters[i].Value = values[i] ?? DBNull.Value;
            }
            using var reader = command.ExecuteReader();
            while (reader.Read()) row(reader);
        }
        catch (SqliteException error) { throw ImportException.Unreadable(error.SqliteErrorCode); }
        finally { if (!idle.TryAdd(sql, command)) command.Dispose(); }
    }

    public void Transaction(Action body)
    {
        Execute("BEGIN IMMEDIATE");
        try
        {
            body();
            Execute("COMMIT");
        }
        catch
        {
            try { Execute("ROLLBACK"); } catch (ImportException) { }
            throw;
        }
    }

    /// Empty when there is no such table.
    public HashSet<string> Columns(string table)
    {
        var names = new HashSet<string>();
        Query("SELECT name FROM pragma_table_info($1)", row => names.Add(row.GetString(0)), table);
        return names;
    }

    public void Dispose()
    {
        foreach (var command in idle.Values) command.Dispose();
        idle.Clear();
        connection.Dispose();
    }
}

public static class SqliteRow
{
    public static long? Int(this SqliteDataReader row, int column) => row.IsDBNull(column) ? null : row.GetInt64(column);
    public static double? Real(this SqliteDataReader row, int column) => row.IsDBNull(column) ? null : row.GetDouble(column);
    public static string? Text(this SqliteDataReader row, int column) => row.IsDBNull(column) ? null : row.GetString(column);
    public static byte[]? Blob(this SqliteDataReader row, int column) => row.IsDBNull(column) ? null : row.GetFieldValue<byte[]>(column);
}
