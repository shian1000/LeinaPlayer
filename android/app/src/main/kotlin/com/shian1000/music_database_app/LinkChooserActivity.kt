package com.shian1000.music_database_app

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import org.json.JSONObject

/**
 * A tapped YouTube or Spotify link: a sheet over half the screen asks whether to open it in
 * Leina Player, the service's own app or a browser — unless a choice was remembered
 * (Ustawienia › Otwieranie linków) — or to save it for later with the person who sent it
 * ([LaterLinks], shown in Ja › Na później). "Od kogo" picks the friend who sent it — the one
 * picked in the last few minutes already — and whatever it's opened in then becomes their
 * recommendation (Ja › Znajomi). A video or track opened in Leina
 * Radio asks once more: play it now, next, or at the end of the queue ([EXTRA_PLAY]). Native and translucent, so it shows at once over the app
 * the link was tapped in, without starting Flutter. A link shared to the app ("Udostępnij") is
 * the choice already: a video or track only gets "Jak odtworzyć?", anything else goes straight
 * to [MainActivity]. With "Odtwarzaj w tle" on ([LinkTargets.playInBackground]) a video or track
 * goes to the app already running instead, which plays or queues it without coming up: with
 * its music service in the foreground the sheet closes at once and the app says what it did
 * later; otherwise the sheet stays, saying "Szukam utworu…", until it's done (only while it
 * shows does Android 12+ let the app start playing). With the app not running it opens as before.
 */
class LinkChooserActivity : Activity() {
    private lateinit var uri: Uri
    private lateinit var service: LinkService
    private lateinit var root: FrameLayout
    private lateinit var sheet: LinearLayout

    /** What the sheet shows under its handle: the choices, "Od kogo?" or "Jak odtworzyć?". */
    private lateinit var content: LinearLayout
    private lateinit var look: Look
    private lateinit var face: Typeface

    /** On "Od kogo?" or "Jak odtworzyć?": Back returns to the choices. */
    private var onSubPage = false

    /** "Od kogo?" was opened from "Jak odtworzyć?", so it returns there, not to the choices. */
    private var peopleFromPlayModes = false

    /** "Od kogo": the friend who sent the link, `null` when nobody is picked. */
    private var fromId: String? = null
    private var fromName: String? = null

    /** Shared to the app: only "Jak odtworzyć?", with nothing to go back to. */
    private var shared = false
    private var closing = false

    /** What the link is, once the service said so ([LinkNames]). */
    private var linkName: LinkName? = null

    /** The two lines under the current page's title: what the link is, and its address. */
    private var kindLine: TextView? = null
    private var addressLine: TextView? = null

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(AppLanguage.wrap(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent?.action == Intent.ACTION_SEND) {
            onShared(intent.getStringExtra(Intent.EXTRA_TEXT))
            return
        }
        val data = intent?.data
        if (data?.host == LEINA_HOST) {
            // Leina Player's own link: nothing to choose.
            try {
                startActivity(
                    Intent(Intent.ACTION_VIEW, data, this, MainActivity::class.java)
                        .addFlags(MAIN_FLAGS),
                )
            } catch (e: Exception) {
                Toast.makeText(this, getString(R.string.link_open_failed), Toast.LENGTH_SHORT).show()
            }
            finishNow()
            return
        }
        val linkService = data?.let { LinkService.of(it) }
        if (data == null || linkService == null) {
            finish()
            return
        }
        uri = data
        service = linkService
        val remembered = LinkTargets.choice(this, service)
        if (remembered == LinkChoice.LEINA && kind().playable && LinkTargets.playInBackground(this)) {
            // Music playing: no sheet at all, the app says what it did.
            if (LinkTargets.musicServiceInForeground(this)) {
                playInBackground(kind(), null, atOnce = true)
            } else {
                buildSheet(working = true)
            }
            return
        }
        if (remembered != LinkChoice.ASK) {
            // Leina Player can't do anything with a channel page and the like.
            open(if (remembered == LinkChoice.LEINA && !kind().supported) LinkChoice.APP else remembered)
            finish()
            return
        }
        buildSheet()
    }

    /**
     * "Udostępnij" to Leina Player: the first link in the text (YouTube and Spotify share it with
     * a title before it), as Dart's `incoming_links.dart` finds it.
     */
    private fun onShared(text: String?) {
        val link = text?.let { Regex("https?://\\S+").find(it)?.value }?.let(Uri::parse)
        val linkService = link?.let { LinkService.of(it) }
        if (link != null && linkService != null) {
            uri = link
            service = linkService
            if (kind().playable) {
                shared = true
                buildSheet()
                return
            }
        }
        try {
            startActivity(
                Intent(Intent.ACTION_SEND).setClass(this, MainActivity::class.java)
                    .setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
                    .addFlags(MAIN_FLAGS),
            )
        } catch (e: Exception) {
            Toast.makeText(this, getString(R.string.link_open_failed), Toast.LENGTH_SHORT).show()
        }
        finishNow()
    }

    @Deprecated("Still called with the old back handling this app uses.")
    override fun onBackPressed() = if (onSubPage) goBack() else close()

    /** From "Od kogo?" back to the page it was opened from, from "Jak odtworzyć?" to the choices. */
    private fun goBack() =
        if (shared || peopleFromPlayModes) showPlayModes(kind()) else showChoices()

    /** What the link points at, as far as the address tells. */
    private data class Kind(
        val label: String,
        val leinaAction: String,
        val supported: Boolean,
        val playable: Boolean = false,
    )

    private fun kind(): Kind {
        val segments = uri.pathSegments.filter { it.isNotEmpty() }
        val first = segments.firstOrNull()
        return when (service) {
            LinkService.YOUTUBE -> when {
                first == "playlist" && uri.getQueryParameter("list") != null ->
                    Kind(getString(R.string.link_youtube_playlist), getString(R.string.link_action_import), true)
                uri.host == "youtu.be" && first != null ||
                    first == "watch" && uri.getQueryParameter("v") != null ||
                    first in setOf("shorts", "live", "embed") && segments.size > 1 ->
                    Kind(getString(R.string.link_youtube_video), getString(R.string.link_action_play), true, playable = true)
                else -> Kind(getString(R.string.link_youtube_other), getString(R.string.link_youtube_unsupported), false)
            }
            LinkService.SPOTIFY -> {
                val type = segments.dropWhile { it.startsWith("intl-") || it == "embed" }
                    .firstOrNull()
                when {
                    uri.host != "open.spotify.com" ->
                        Kind(getString(R.string.link_spotify_other), getString(R.string.link_action_play_or_import), true)
                    type == "track" -> Kind(getString(R.string.link_spotify_track), getString(R.string.link_action_play), true, playable = true)
                    type == "album" -> Kind(getString(R.string.link_spotify_album), getString(R.string.link_action_import), true)
                    type == "playlist" ->
                        Kind(getString(R.string.link_spotify_playlist), getString(R.string.link_action_import), true)
                    else -> Kind(
                        getString(R.string.link_spotify_other),
                        getString(R.string.link_spotify_unsupported),
                        false,
                    )
                }
            }
        }
    }

    /** [play]: [PLAY_NEXT] or [PLAY_END] for Leina Player; else it plays now. */
    private fun open(choice: LinkChoice, play: String? = null): Boolean = when (choice) {
        LinkChoice.ASK, LinkChoice.LEINA -> try {
            startActivity(
                Intent(Intent.ACTION_VIEW, uri, this, MainActivity::class.java)
                    .addFlags(MAIN_FLAGS)
                    .apply { if (play != null) putExtra(EXTRA_PLAY, play) },
            )
            true
        } catch (e: Exception) {
            false
        }
        LinkChoice.APP -> LinkTargets.openInApp(this, uri, LinkTargets.serviceApp(this, service))
        LinkChoice.BROWSER -> LinkTargets.openInBrowser(this, uri)
    }

    // --- The sheet ---

    private data class Look(
        val sheet: Int,
        val pressed: Int,
        val text: Int,
        val textSecondary: Int,
        val accent: Int,
        val divider: Int,
        val monospace: Boolean,
    )

    /** The app's current theme (sent by Flutter), else plain dark or light. */
    private fun look(): Look {
        val night = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
            Configuration.UI_MODE_NIGHT_YES
        try {
            val json = LinkTargets.prefs(this).getString(LinkTargets.LOOK_KEY, null)
            if (json != null) {
                val all = JSONObject(json)
                val dark = when (all.optString("mode")) {
                    "dark" -> true
                    "light" -> false
                    else -> night
                }
                val theme = all.getJSONObject(if (dark) "dark" else "light")
                fun color(name: String) = theme.getLong(name).toInt()
                return Look(
                    sheet = color("surface"),
                    pressed = color("surfaceHigh"),
                    text = color("textPrimary"),
                    textSecondary = color("textSecondary"),
                    accent = color("accent"),
                    divider = color("divider"),
                    monospace = theme.optString("fontFamily") == "monospace",
                )
            }
        } catch (e: Exception) {
            // Never saved yet, or from an older version: the plain look.
        }
        return if (night) {
            Look(0xFF1F1F1F.toInt(), 0xFF2A2A2A.toInt(), Color.WHITE, 0xFFB3B3B3.toInt(),
                0xFF1ED760.toInt(), 0xFF333333.toInt(), false)
        } else {
            Look(Color.WHITE, 0xFFEDEDED.toInt(), 0xFF121212.toInt(), 0xFF6A6A6A.toInt(),
                0xFF1DB954.toInt(), 0xFFE0E0E0.toInt(), false)
        }
    }

    private fun dp(value: Int) = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), resources.displayMetrics,
    ).toInt()


    private fun text(value: String, size: Float, color: Int, bold: Boolean = false) =
        TextView(this).apply {
            text = value
            setTextSize(TypedValue.COMPLEX_UNIT_SP, size)
            setTextColor(color)
            typeface = Typeface.create(face, if (bold) Typeface.BOLD else Typeface.NORMAL)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }

    private fun pressable(view: View) {
        view.background = RippleDrawable(
            ColorStateList.valueOf(look.pressed), null, ColorDrawable(Color.WHITE),
        )
        view.isClickable = true
    }

    /** A sheet row: [icon] (44 dp), a title and a subtitle. */
    private fun row(icon: View, title: String, subtitle: String?, onClick: () -> Unit): View {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(24), dp(10), dp(24), dp(10))
            minimumHeight = dp(68)
            pressable(this)
            setOnClickListener { onClick() }
        }
        row.addView(icon, LinearLayout.LayoutParams(dp(44), dp(44)).apply { marginEnd = dp(18) })
        row.addView(
            LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                addView(text(title, 17f, look.text, bold = true))
                if (subtitle != null) addView(text(subtitle, 13f, look.textSecondary))
            },
            LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f),
        )
        return row
    }

    private fun appIcon(drawable: Drawable?) = ImageView(this).apply { setImageDrawable(drawable) }

    /** A round icon like an avatar: [glyph] (a letter) or [iconRes] on the chip colour. */
    private fun roundIcon(glyph: String? = null, iconRes: Int? = null): View {
        val circle = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(look.pressed)
        }
        return if (iconRes != null) {
            ImageView(this).apply {
                background = circle
                setImageResource(iconRes)
                imageTintList = ColorStateList.valueOf(look.text)
                setPadding(dp(10), dp(10), dp(10), dp(10))
            }
        } else {
            text(glyph ?: "", 18f, look.text, bold = true).apply {
                background = circle
                gravity = Gravity.CENTER
            }
        }
    }

    private fun divider() = View(this).apply { setBackgroundColor(look.divider) }

    private fun dividerParams() = LinearLayout.LayoutParams(MATCH_PARENT, dp(1)).apply {
        topMargin = dp(8)
        marginStart = dp(24)
        marginEnd = dp(24)
    }

    private fun header(title: String, kind: Kind) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(dp(24), 0, dp(24), dp(12))
        addView(text(title, 22f, look.text, bold = true))
        kindLine = text(kind.label, 15f, look.text).apply { setPadding(0, dp(6), 0, 0) }
        addressLine = text(uri.toString(), 13f, look.textSecondary).apply {
            ellipsize = TextUtils.TruncateAt.MIDDLE
        }
        addView(kindLine)
        addView(addressLine)
        showName(kind)
    }

    /**
     * The name takes the kind's line and the kind the address's, so nothing on the sheet moves
     * under a finger when the answer comes.
     */
    private fun showName(kind: Kind) {
        val name = linkName ?: return
        kindLine?.let {
            it.text = name.title
            it.typeface = Typeface.create(face, Typeface.BOLD)
            slide(it)
        }
        addressLine?.let {
            it.text = if (name.by == null) kind.label else "${kind.label} · ${name.by}"
            it.ellipsize = TextUtils.TruncateAt.END
        }
    }

    /** A text too long for its line slides, like the app's `ScrollingText`. */
    private fun slide(view: TextView) {
        view.isSingleLine = true
        view.ellipsize = TextUtils.TruncateAt.MARQUEE
        view.marqueeRepeatLimit = -1
        // A marquee runs only in a focused or selected view.
        view.isSelected = true
    }

    private fun askName() {
        if (!LinkTargets.showNames(this)) return
        val link = uri
        val from = service
        Thread {
            val name = LinkNames.of(link, from) ?: return@Thread
            runOnUiThread {
                if (isFinishing || isDestroyed) return@runOnUiThread
                linkName = name
                showName(kind())
            }
        }.start()
    }

    /** [working]: straight to "Szukam utworu…", for a remembered Leina Player choice. */
    private fun buildSheet(working: Boolean = false) {
        LaterLinks.recentPerson(this)?.let {
            fromId = it.optString("id")
            fromName = it.optString("name")
        }
        look = look()
        face = if (look.monospace) Typeface.MONOSPACE else Typeface.DEFAULT

        root = FrameLayout(this).apply {
            setBackgroundColor(0x99000000.toInt())
            alpha = 0f
            setOnClickListener { close() }
        }
        sheet = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            minimumHeight = resources.displayMetrics.heightPixels / 2
            background = GradientDrawable().apply {
                setColor(look.sheet)
                val r = dp(28).toFloat()
                cornerRadii = floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f)
            }
        }
        root.addView(sheet, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, Gravity.BOTTOM))

        sheet.addView(
            View(this).apply {
                background = GradientDrawable().apply {
                    setColor(look.textSecondary)
                    cornerRadius = dp(2).toFloat()
                }
                alpha = 0.4f
            },
            LinearLayout.LayoutParams(dp(32), dp(4)).apply {
                gravity = Gravity.CENTER_HORIZONTAL
                topMargin = dp(12)
                bottomMargin = dp(16)
            },
        )
        content = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        sheet.addView(content, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        when {
            working -> playInBackground(kind(), null, atOnce = false)
            shared -> showPlayModes(kind())
            else -> showChoices()
        }
        askName()

        // Edge to edge (Android 15+ always): the sheet runs under the navigation bar, its
        // content stays above it — and above the keyboard while a new person's name is typed.
        val bottomPadding = sheet.paddingBottom
        root.setOnApplyWindowInsetsListener { _, insets ->
            val bottom = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                maxOf(
                    insets.getInsets(WindowInsets.Type.systemBars()).bottom,
                    insets.getInsets(WindowInsets.Type.ime()).bottom,
                )
            } else {
                @Suppress("DEPRECATION")
                insets.systemWindowInsetBottom
            }
            sheet.setPadding(0, 0, 0, bottomPadding + bottom)
            insets
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
        }
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        setContentView(root)

        sheet.post {
            sheet.translationY = sheet.height.toFloat()
            sheet.animate().translationY(0f).setDuration(220).start()
            root.animate().alpha(1f).setDuration(220).start()
        }
    }

    /** Where to open the link, or "Zapisz na później". */
    private fun showChoices() {
        onSubPage = false
        hideKeyboard()
        content.removeAllViews()
        val kind = kind()
        content.addView(header(getString(R.string.link_open_in), kind))

        fun choiceRow(icon: Drawable?, title: String, subtitle: String, choice: LinkChoice) {
            content.addView(
                row(appIcon(icon), title, subtitle) {
                    if (choice == LinkChoice.LEINA && kind.playable) {
                        showPlayModes(kind)
                    } else {
                        recommend(kind)
                        open(choice)
                        finishNow()
                    }
                },
                LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
            )
        }

        val pm = packageManager
        if (kind.supported) {
            choiceRow(applicationInfo.loadIcon(pm), applicationInfo.loadLabel(pm).toString(),
                kind.leinaAction, LinkChoice.LEINA)
        }
        val serviceApp = LinkTargets.serviceApp(this, service)
        if (LinkTargets.isInstalled(this, serviceApp)) {
            val info = pm.getApplicationInfo(serviceApp, 0)
            choiceRow(info.loadIcon(pm), info.loadLabel(pm).toString(), getString(R.string.link_open_in_app),
                LinkChoice.APP)
        }
        LinkTargets.browserPackage(this)?.let { browser ->
            val info = pm.getApplicationInfo(browser, 0)
            choiceRow(info.loadIcon(pm), info.loadLabel(pm).toString(), getString(R.string.link_open_in_browser),
                LinkChoice.BROWSER)
        }
        if (kind.supported) {
            content.addView(divider(), dividerParams())
            content.addView(
                row(
                    roundIcon(iconRes = R.drawable.ic_save_later), getString(R.string.link_save_later),
                    fromName?.let { getString(R.string.link_from, it) }
                        ?: getString(R.string.link_save_later_subtitle),
                ) {
                    val id = fromId
                    val name = fromName
                    if (id != null && name != null) saveFor(id, name, kind) else showPeople(pick = false)
                },
                LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
            )
            content.addView(divider(), dividerParams())
            content.addView(fromRow(), LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        }

        content.addView(divider(), dividerParams())
        content.addView(
            text(getString(R.string.link_change_in_settings), 12f, look.textSecondary).apply {
                setPadding(dp(24), 0, dp(24), dp(16))
                maxLines = 2
            },
        )
    }

    /**
     * "Jak odtworzyć?" after Leina Player was picked for a video or track. A remembered Leina
     * Radio choice never gets here: it plays now, as before this question existed.
     */
    private fun showPlayModes(kind: Kind) {
        onSubPage = !shared
        peopleFromPlayModes = false
        hideKeyboard()
        content.removeAllViews()
        content.addView(header(getString(R.string.link_how_to_play), kind))
        fun modeRow(iconRes: Int, title: String, subtitle: String, play: String?) {
            content.addView(
                row(roundIcon(iconRes = iconRes), title, subtitle) {
                    recommend(kind)
                    if (LinkTargets.playInBackground(this)) {
                        playInBackground(kind, play)
                    } else {
                        open(LinkChoice.LEINA, play)
                        finishNow()
                    }
                },
                LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
            )
        }
        modeRow(R.drawable.ic_play_now, getString(R.string.link_play_now), getString(R.string.link_play_now_subtitle), null)
        modeRow(R.drawable.ic_play_next, getString(R.string.link_play_next), getString(R.string.link_play_next_subtitle),
            PLAY_NEXT)
        modeRow(R.drawable.ic_add_to_queue, getString(R.string.link_add_to_queue), getString(R.string.link_add_to_queue_subtitle), PLAY_END)
        content.addView(divider(), dividerParams())
        content.addView(
            fromRow(fromPlayModes = true), LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
        )
        content.addView(divider(), dividerParams())
        if (shared) {
            content.addView(
                text(getString(R.string.link_cancel), 15f, look.textSecondary, bold = true).apply {
                    setPadding(dp(24), dp(14), dp(24), dp(16))
                    pressable(this)
                    setOnClickListener { close() }
                },
                LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
            )
        } else {
            content.addView(backRow(), LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        }
    }

    /**
     * "Odtwarzaj w tle": the link goes to the app already running. With its music service in
     * the foreground the sheet closes as soon as Dart has taken the link; else it waits for the
     * work and closes with what was done as a toast. Not running, or not ready for it: opened as
     * before.
     */
    private fun playInBackground(
        kind: Kind,
        play: String?,
        atOnce: Boolean = LinkTargets.musicServiceInForeground(this),
    ) {
        val app = applicationContext
        val sent = MainActivity.sendLinkInBackground(uri.toString(), play, atOnce) { handled, message ->
            if (!handled) {
                if (!open(LinkChoice.LEINA, play)) {
                    Toast.makeText(app, getString(R.string.link_open_failed), Toast.LENGTH_SHORT).show()
                }
                finishNow()
                return@sendLinkInBackground
            }
            if (message != null) Toast.makeText(app, message, Toast.LENGTH_LONG).show()
            close()
        }
        if (!sent) {
            open(LinkChoice.LEINA, play)
            finishNow()
            return
        }
        // Dart answers within a frame or two: nothing to show meanwhile.
        if (!atOnce) showWorking(kind)
    }

    /** "Szukam utworu…" while the running app looks the song up; Back or a tap outside hides it. */
    private fun showWorking(kind: Kind) {
        onSubPage = false
        content.removeAllViews()
        content.addView(header(getString(R.string.link_working), kind))
        content.addView(
            LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(24), dp(8), dp(24), dp(24))
                addView(
                    ProgressBar(this@LinkChooserActivity).apply {
                        isIndeterminate = true
                        indeterminateTintList = ColorStateList.valueOf(look.accent)
                    },
                    LinearLayout.LayoutParams(dp(32), dp(32)).apply { marginEnd = dp(18) },
                )
                addView(
                    text(getString(R.string.link_working_hint), 14f, look.textSecondary).apply {
                        maxLines = 3
                    },
                    LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f),
                )
            },
            LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
        )
    }

    private fun backRow() = text(getString(R.string.link_back), 15f, look.textSecondary, bold = true).apply {
        setPadding(dp(24), dp(14), dp(24), dp(16))
        pressable(this)
        setOnClickListener { goBack() }
    }

    /** "Od: Kasia" / "Od kogo?": who sent the link, changed on "Od kogo?". */
    private fun fromRow(fromPlayModes: Boolean = false): View {
        val name = fromName
        return row(
            roundIcon(glyph = name?.take(1)?.uppercase() ?: "?"),
            if (name != null) getString(R.string.link_from, name) else getString(R.string.link_from_whom),
            getString(if (name != null) R.string.link_from_change else R.string.link_from_pick),
        ) {
            peopleFromPlayModes = fromPlayModes
            showPeople(pick = true)
        }
    }

    /** The link becomes a recommendation of the friend picked in "Od kogo", if any. */
    private fun recommend(kind: Kind) {
        val id = fromId ?: return
        if (!kind.supported) return
        LaterLinks.recommend(this, uri.toString(), service.key, kind.label, id)
    }

    private fun pickFrom(id: String?, name: String?) {
        fromId = id
        fromName = name
        hideKeyboard()
        goBack()
    }

    /**
     * "Od kogo?": the people links came from before, or a new one. [pick]: only picks who sent
     * it ("Od kogo"); otherwise saves it for later from them.
     */
    private fun showPeople(pick: Boolean) {
        onSubPage = true
        content.removeAllViews()
        val kind = kind()
        content.addView(header(getString(R.string.link_from_whom), kind))

        val people = LaterLinks.people(this)
        val newPerson = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        content.addView(newPerson, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        fun showNewPersonRow() {
            newPerson.removeAllViews()
            newPerson.addView(
                row(roundIcon(glyph = "+"), getString(R.string.link_new_person), null) {
                    showNameField(newPerson, kind, pick)
                },
                LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
            )
        }
        if (people.isEmpty()) showNameField(newPerson, kind, pick) else showNewPersonRow()
        if (pick && fromId != null) {
            content.addView(
                row(roundIcon(glyph = "–"), getString(R.string.link_from_nobody), null) {
                    pickFrom(null, null)
                },
                LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
            )
        }

        if (people.isNotEmpty()) {
            val list = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
            for (person in people) {
                val name = person.optString("name")
                list.addView(
                    row(roundIcon(glyph = name.take(1).uppercase()), name, null) {
                        if (pick) pickFrom(person.getString("id"), name)
                        else saveFor(person.getString("id"), name, kind)
                    },
                    LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
                )
            }
            // Many people: the list scrolls, the sheet stays below the status bar.
            val scroll = ScrollView(this).apply { addView(list) }
            content.addView(scroll, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
            scroll.post {
                val max = resources.displayMetrics.heightPixels / 2
                if (scroll.height > max) {
                    scroll.layoutParams = scroll.layoutParams.apply { height = max }
                }
            }
        }

        content.addView(divider(), dividerParams())
        content.addView(backRow(), LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
    }

    /** Typing a new person's name in place of the "Nowa osoba" row. */
    private fun showNameField(into: LinearLayout, kind: Kind, pick: Boolean) {
        into.removeAllViews()
        val field = EditText(this).apply {
            hint = getString(R.string.link_name_hint)
            setTextColor(look.text)
            setHintTextColor(look.textSecondary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
            typeface = face
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_WORDS
            imeOptions = EditorInfo.IME_ACTION_DONE
            // Some vendors' default field (EMUI) is a filled block in the accent colour.
            background = GradientDrawable().apply {
                setColor(Color.TRANSPARENT)
                setStroke(dp(1), look.accent)
                cornerRadius = dp(8).toFloat()
            }
            setPadding(dp(14), dp(12), dp(14), dp(12))
        }
        fun submit() {
            val name = field.text.toString().trim()
            if (name.isEmpty()) return
            val id = LaterLinks.addPerson(this, name)
            if (pick) pickFrom(id, name) else saveFor(id, name, kind)
        }
        field.setOnEditorActionListener { _, action, _ ->
            if (action == EditorInfo.IME_ACTION_DONE) submit()
            true
        }
        val save = text(getString(R.string.link_save), 15f, look.accent, bold = true).apply {
            setPadding(dp(16), dp(12), dp(16), dp(12))
            pressable(this)
            setOnClickListener { submit() }
        }
        into.addView(
            LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(24), dp(8), dp(12), dp(8))
                addView(field, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
                addView(save)
            },
            LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
        )
        field.requestFocus()
        field.post {
            getSystemService(InputMethodManager::class.java)
                ?.showSoftInput(field, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    private fun saveFor(personId: String, name: String, kind: Kind) {
        LaterLinks.save(this, uri.toString(), service.key, kind.label, personId)
        hideKeyboard()
        Toast.makeText(applicationContext, getString(R.string.link_saved_later, name), Toast.LENGTH_SHORT)
            .show()
        close()
    }

    private fun hideKeyboard() {
        val token = currentFocus?.windowToken ?: return
        getSystemService(InputMethodManager::class.java)?.hideSoftInputFromWindow(token, 0)
    }

    private fun close() {
        if (closing) return
        if (!::sheet.isInitialized) {
            finishNow()
            return
        }
        closing = true
        hideKeyboard()
        root.animate().alpha(0f).setDuration(180).start()
        sheet.animate().translationY(sheet.height.toFloat()).setDuration(180)
            .setListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) = finishNow()
            }).start()
    }

    private fun finishNow() {
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }

    companion object {
        /** How [MainActivity] plays the link: [PLAY_NEXT], [PLAY_END], or now when missing. */
        const val EXTRA_PLAY = "com.shian1000.music_database_app.PLAY"
        const val PLAY_NEXT = "next"
        const val PLAY_END = "end"

        /** Dart's `leinaLinkHost` (`album_link.dart`). */
        private const val LEINA_HOST = "shian1000.github.io"
        private const val MAIN_FLAGS = Intent.FLAG_ACTIVITY_NEW_TASK or
            Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
    }
}
