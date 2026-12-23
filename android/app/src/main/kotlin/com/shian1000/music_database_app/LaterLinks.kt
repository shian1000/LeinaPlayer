package com.shian1000.music_database_app

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * "Na później": links saved from [LinkChooserActivity] with the person who sent them, and the
 * friends' recommendations — every link the sheet was given with a person picked ("Od kogo"),
 * whatever it was opened in, every link saved for later, and songs marked by hand in the app
 * (those have no link: an empty `url` and a `track`). Kept here rather than in Dart's
 * local.db because the sheet saves without starting Flutter; Dart reads and changes them over
 * the links channel (`lib/src/data/later_links.dart`).
 */
object LaterLinks {
    private const val PREFS = "later_links"
    private const val PEOPLE = "people"
    private const val LINKS = "links"
    private const val RECOMMENDATIONS = "recommendations"

    /** Links saved for later before recommendations existed became ones once. */
    private const val MIGRATED = "recommendationsFromLinks"

    /** How long the person last picked stays picked in the next sheet ("Od kogo"). */
    private const val RECENT_PERSON_MS = 15 * 60 * 1000L

    private fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun read(context: Context, key: String): MutableList<JSONObject> {
        val raw = prefs(context).getString(key, null) ?: return mutableListOf()
        return try {
            val array = JSONArray(raw)
            MutableList(array.length()) { array.getJSONObject(it) }
        } catch (e: Exception) {
            mutableListOf()
        }
    }

    private fun write(context: Context, key: String, items: List<JSONObject>) {
        prefs(context).edit().putString(key, JSONArray(items).toString()).apply()
    }

    /** People, the one picked most recently first. */
    fun people(context: Context): List<JSONObject> =
        read(context, PEOPLE).sortedByDescending { it.optLong("usedAt") }

    /** The person picked in a sheet within the last few minutes: friends send several at once. */
    fun recentPerson(context: Context): JSONObject? = people(context).firstOrNull {
        System.currentTimeMillis() - it.optLong("usedAt") < RECENT_PERSON_MS
    }

    /** Everything, for Dart: `{"people": [...], "links": [...], "recommendations": [...]}`. */
    fun all(context: Context): String {
        migrate(context)
        return JSONObject()
            .put(PEOPLE, JSONArray(read(context, PEOPLE)))
            .put(LINKS, JSONArray(read(context, LINKS)))
            .put(RECOMMENDATIONS, JSONArray(read(context, RECOMMENDATIONS)))
            .toString()
    }

    private fun migrate(context: Context) {
        if (prefs(context).getBoolean(MIGRATED, false)) return
        val recommendations = read(context, RECOMMENDATIONS)
        for (link in read(context, LINKS)) {
            if (link.has("deletedAt")) continue
            recommendations.add(recommendationOf(link))
        }
        write(context, RECOMMENDATIONS, recommendations)
        prefs(context).edit().putBoolean(MIGRATED, true).apply()
    }

    private fun recommendationOf(link: JSONObject): JSONObject = JSONObject()
        .put("id", UUID.randomUUID().toString())
        .put("url", link.optString("url"))
        .put("service", link.optString("service"))
        .put("kind", link.optString("kind"))
        .put("personId", link.optString("personId"))
        .put("receivedAt", link.optLong("savedAt"))
        .put("laterLinkId", link.optString("id"))

    /** Puts [json] (what [all] gives) in place of everything: a restored backup. */
    fun replaceAll(context: Context, json: String) {
        val all = JSONObject(json)
        val people = all.optJSONArray(PEOPLE) ?: JSONArray()
        val links = all.optJSONArray(LINKS) ?: JSONArray()
        val recommendations = all.optJSONArray(RECOMMENDATIONS)
        prefs(context).edit()
            .putString(PEOPLE, people.toString())
            .putString(LINKS, links.toString())
            .putString(RECOMMENDATIONS, (recommendations ?: JSONArray()).toString())
            // A backup from before recommendations: its links become ones.
            .putBoolean(MIGRATED, recommendations != null)
            .commit()
    }

    /** The person called [name] (case aside), added when there's none; returns its id. */
    fun addPerson(context: Context, name: String): String {
        val people = read(context, PEOPLE)
        people.firstOrNull { it.optString("name").equals(name, ignoreCase = true) }
            ?.let { return it.getString("id") }
        val id = UUID.randomUUID().toString()
        people.add(JSONObject().put("id", id).put("name", name).put("usedAt", 0L))
        write(context, PEOPLE, people)
        return id
    }

    fun renamePerson(context: Context, id: String, name: String) {
        val people = read(context, PEOPLE)
        people.firstOrNull { it.optString("id") == id }?.put("name", name)
        write(context, PEOPLE, people)
    }

    /** The person and every link and recommendation from them. */
    fun removePerson(context: Context, id: String) {
        write(context, PEOPLE, read(context, PEOPLE).filter { it.optString("id") != id })
        write(context, LINKS, read(context, LINKS).filter { it.optString("personId") != id })
        write(
            context, RECOMMENDATIONS,
            read(context, RECOMMENDATIONS).filter { it.optString("personId") != id },
        )
    }

    /**
     * [personId] sent [url]: a recommendation, or the same one again moved to now. [laterLinkId]:
     * the link saved for later it came with.
     */
    fun recommend(
        context: Context,
        url: String,
        service: String,
        kind: String,
        personId: String,
        laterLinkId: String? = null,
    ) {
        val now = System.currentTimeMillis()
        val recommendations = read(context, RECOMMENDATIONS)
        val same = recommendations.firstOrNull {
            it.optString("url") == url && it.optString("personId") == personId
        }
        if (same != null) {
            same.put("receivedAt", now)
            if (laterLinkId != null) same.put("laterLinkId", laterLinkId)
        } else {
            recommendations.add(
                JSONObject()
                    .put("id", UUID.randomUUID().toString())
                    .put("url", url)
                    .put("service", service)
                    .put("kind", kind)
                    .put("personId", personId)
                    .put("receivedAt", now)
                    .apply { if (laterLinkId != null) put("laterLinkId", laterLinkId) },
            )
        }
        write(context, RECOMMENDATIONS, recommendations)
        touchPerson(context, personId, now)
    }

    private fun touchPerson(context: Context, personId: String, now: Long) {
        val people = read(context, PEOPLE)
        people.firstOrNull { it.optString("id") == personId }?.put("usedAt", now)
        write(context, PEOPLE, people)
    }

    /** Changes the fields of recommendation [id] given in [fields] (`null` removes one). */
    fun updateRecommendation(context: Context, id: String, fields: Map<String, Any?>) {
        val recommendations = read(context, RECOMMENDATIONS)
        val item = recommendations.firstOrNull { it.optString("id") == id } ?: return
        for ((key, value) in fields) {
            if (key == "id") continue
            if (value == null) item.remove(key) else item.put(key, value)
        }
        write(context, RECOMMENDATIONS, recommendations)
    }

    /** Adds [items] (a JSON array of recommendations without an `id`): songs marked by hand. */
    fun addRecommendations(context: Context, items: String) {
        val added = JSONArray(items)
        val recommendations = read(context, RECOMMENDATIONS)
        for (i in 0 until added.length()) {
            recommendations.add(
                added.getJSONObject(i).put("id", UUID.randomUUID().toString()),
            )
        }
        write(context, RECOMMENDATIONS, recommendations)
    }

    fun removeRecommendations(context: Context, ids: Collection<String>) {
        val gone = ids.toSet()
        write(
            context, RECOMMENDATIONS,
            read(context, RECOMMENDATIONS).filter { it.optString("id") !in gone },
        )
    }

    fun save(context: Context, url: String, service: String, kind: String, personId: String) {
        val now = System.currentTimeMillis()
        val links = read(context, LINKS)
        // The same link from the same person again only moves it to the top, keeping its id
        // (shared with MusicDatabase once synced).
        val same = links.firstOrNull {
            it.optString("url") == url && it.optString("personId") == personId &&
                !it.has("deletedAt")
        }
        val id = if (same != null) {
            same.put("savedAt", now).put("updatedAt", now).remove("openedAt")
            if (same.has("account")) same.put("dirty", true)
            same.getString("id")
        } else {
            UUID.randomUUID().toString().also {
                links.add(
                    JSONObject()
                        .put("id", it)
                        .put("url", url)
                        .put("service", service)
                        .put("kind", kind)
                        .put("personId", personId)
                        .put("savedAt", now),
                )
            }
        }
        write(context, LINKS, links)
        recommend(context, url, service, kind, personId, laterLinkId = id)
    }

    /** Changes the fields of link [id] given in [fields] (`null` removes one). */
    fun updateLink(context: Context, id: String, fields: Map<String, Any?>) {
        val links = read(context, LINKS)
        val link = links.firstOrNull { it.optString("id") == id } ?: return
        for ((key, value) in fields) {
            if (key == "id") continue
            if (value == null) link.remove(key) else link.put(key, value)
        }
        write(context, LINKS, links)
    }

    /** Stores [link] (with its `id`, from MusicDatabase) in place of the one with its id. */
    fun putLink(context: Context, link: Map<String, Any?>) {
        val id = link["id"] as? String ?: return
        val links = read(context, LINKS).filter { it.optString("id") != id }.toMutableList()
        val json = JSONObject()
        for ((key, value) in link) if (value != null) json.put(key, value)
        links.add(json)
        write(context, LINKS, links)
        // A link the account saved on another phone was a recommendation there too.
        val recommendations = read(context, RECOMMENDATIONS)
        if (!json.has("deletedAt") && recommendations.none { it.optString("laterLinkId") == id }) {
            recommendations.add(recommendationOf(json))
            write(context, RECOMMENDATIONS, recommendations)
        }
    }

    fun removeLink(context: Context, id: String) {
        write(context, LINKS, read(context, LINKS).filter { it.optString("id") != id })
    }
}
