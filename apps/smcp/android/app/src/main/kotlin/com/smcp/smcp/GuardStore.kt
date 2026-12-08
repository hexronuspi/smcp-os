package com.smcp.smcp

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONArray
import java.io.File

class GuardStore(private val c: Context) : SQLiteOpenHelper(c, "guard.db", null, 1) {
    class Row(val id: Long, val blob: ByteArray, val at: Long)

    init {
        setWriteAheadLoggingEnabled(true)
    }

    override fun onConfigure(db: SQLiteDatabase) {
        db.execSQL("pragma synchronous=normal")
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("create table q(id integer primary key autoincrement, b blob not null, at integer not null)")
        db.execSQL("create table em(id integer primary key autoincrement, r text not null, at text not null)")
    }

    override fun onUpgrade(db: SQLiteDatabase, o: Int, n: Int) {}

    fun add(b: ByteArray, at: Long) {
        writableDatabase.insert("q", null, ContentValues().apply { put("b", b); put("at", at) })
    }

    fun take(n: Int): List<Row> = readableDatabase.rawQuery("select id, b, at from q order by id limit $n", null).use {
        buildList { while (it.moveToNext()) add(Row(it.getLong(0), it.getBlob(1), it.getLong(2))) }
    }

    fun drop(upTo: Long) {
        writableDatabase.delete("q", "id<=?", arrayOf("$upTo"))
    }

    fun prune(now: Long) {
        val cut = now - 7 * 86_400_000L
        writableDatabase.delete("q", "at<?", arrayOf("$cut"))
        writableDatabase.delete("em", "at<?", arrayOf(java.time.Instant.ofEpochMilli(cut).toString()))
    }

    fun emAdd(r: String, at: String) {
        writableDatabase.insert("em", null, ContentValues().apply { put("r", r); put("at", at) })
    }

    fun emAll(): List<Triple<Long, String, String>> = readableDatabase.rawQuery("select id, r, at from em order by id", null).use {
        buildList { while (it.moveToNext()) add(Triple(it.getLong(0), it.getString(1), it.getString(2))) }
    }

    fun emDel(id: Long) {
        writableDatabase.delete("em", "id=?", arrayOf("$id"))
    }

    fun migrate() {
        val p = c.getSharedPreferences("smcp_guard", Context.MODE_PRIVATE)
        if (p.getBoolean("migrated", false)) return
        val old = File(c.filesDir, "smcp.db")
        try {
            if (old.exists()) SQLiteDatabase.openDatabase(old.path, null, SQLiteDatabase.OPEN_READWRITE).use { o ->
                val db = writableDatabase
                db.beginTransaction()
                try {
                    o.rawQuery("select blob, captured_at from telemetry_queue order by id", null).use {
                        while (it.moveToNext()) add(it.getBlob(0), it.getLong(1))
                    }
                    db.setTransactionSuccessful()
                } finally {
                    db.endTransaction()
                }
                o.execSQL("delete from telemetry_queue")
            }
        } catch (_: Exception) {}
        val emq = File(c.filesDir, "emq.json")
        try {
            if (emq.exists()) JSONArray(emq.readText()).let { a ->
                for (i in 0 until a.length()) a.getJSONObject(i).let { emAdd(it.getString("reason"), it.getString("at")) }
            }
        } catch (_: Exception) {}
        emq.delete()
        p.edit().putBoolean("migrated", true).apply()
    }
}
