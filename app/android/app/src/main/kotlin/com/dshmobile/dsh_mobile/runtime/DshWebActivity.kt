package com.dshmobile.dsh_mobile.runtime

import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.Typeface
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject
import org.json.JSONTokener

/**
 * In-app WebView for the local DSH web UI and one plugin surface.
 *
 * The authenticated URL is opened in a first-party WebView so the
 * SameSite=Strict cookie flow survives; plugin activation itself travels in
 * the URL fragment and is performed by the gateway's client-side bridge.
 */
class DshWebActivity : Activity() {
    private var webView: WebView? = null
    private var statusView: TextView? = null
    private val handler = Handler(Looper.getMainLooper())
    private var statusChecks = 0

    private val statusPoll = object : Runnable {
        override fun run() {
            val view = webView ?: return
            if (!isSurface) return
            view.evaluateJavascript(
                "(function(){try{return JSON.stringify(window.__dshMobile||null)}catch(e){return null}})()",
            ) { raw ->
                val payload = decodeJavascriptString(raw)
                val status = payload?.let {
                    try {
                        JSONObject(it).optString("status", "")
                    } catch (_: Throwable) {
                        null
                    }
                }
                when (status) {
                    "ok" -> hideStatus()
                    "not-found" -> showStatus("插件页面不存在或已停用")
                    "unsupported" -> showStatus("此插件页面需要在内核 Web 中打开")
                    "too-narrow" -> showStatus("此面板需要更宽的屏幕")
                    "idle" -> {
                        if (statusChecks++ < 33) {
                            handler.postDelayed(this, 300)
                        } else {
                            showStatus("插件页面未激活")
                        }
                    }
                    null -> {
                        if (statusChecks++ < 33) {
                            handler.postDelayed(this, 300)
                        } else {
                            showStatus("当前运行时不支持插件面板")
                        }
                    }
                    else -> showStatus("插件页面状态：$status")
                }
            }
        }
    }

    private val isSurface: Boolean
        get() = intent.getStringExtra(EXTRA_TITLE) != null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val url = intent.getStringExtra(EXTRA_URL)
        if (url.isNullOrBlank()) {
            finish()
            return
        }
        val debuggable =
            (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (debuggable) {
            WebView.setWebContentsDebuggingEnabled(true)
        }

        val title = intent.getStringExtra(EXTRA_TITLE) ?: "DSH 设置"
        val badge = intent.getStringExtra(EXTRA_BADGE)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }
        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = android.view.Gravity.CENTER_VERTICAL
            setPadding(48, 32, 32, 24)
        }
        val titleView = TextView(this).apply {
            text = title
            textSize = 18f
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        bar.addView(titleView)
        if (!badge.isNullOrBlank()) {
            val badgeView = TextView(this).apply {
                text = badge
                textSize = 11f
                typeface = Typeface.DEFAULT_BOLD
                setPadding(16, 4, 16, 4)
                setTextColor(0xFF8B949E.toInt())
            }
            bar.addView(badgeView)
        }
        val close = Button(this).apply {
            text = "关闭"
            setOnClickListener { finish() }
        }
        bar.addView(close)

        val status = TextView(this).apply {
            textSize = 13f
            setPadding(48, 12, 48, 12)
            setTextColor(0xFF8B949E.toInt())
            visibility = if (isSurface) View.VISIBLE else View.GONE
            text = "正在打开插件页面…"
        }
        statusView = status

        val view = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            )
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.databaseEnabled = true
            settings.loadWithOverviewMode = true
            settings.useWideViewPort = true
            webViewClient = LocalWebViewClient()
            CookieManager.getInstance().setAcceptCookie(true)
            CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
        }
        webView = view
        root.addView(bar)
        root.addView(status)
        root.addView(view)
        setContentView(root)
        view.loadUrl(url)
    }

    private inner class LocalWebViewClient : WebViewClient() {
        override fun shouldOverrideUrlLoading(
            view: WebView,
            request: WebResourceRequest,
        ): Boolean {
            val uri = request.url
            val scheme = uri.scheme?.lowercase() ?: return true
            if (scheme == "http" || scheme == "https") {
                val host = uri.host?.lowercase()
                if (host == "127.0.0.1" || host == "localhost" || host == "[::1]" || host == "::1") {
                    return false
                }
                return openExternal(uri)
            }
            // javascript:, file:, content:, intent: and anything else stay blocked.
            return true
        }

        override fun onReceivedHttpError(
            view: WebView,
            request: WebResourceRequest,
            errorResponse: WebResourceResponse,
        ) {
            if (request.isForMainFrame && (errorResponse.statusCode == 401 || errorResponse.statusCode == 403)) {
                showStatus("连接已过期，请返回后重试")
            }
        }

        override fun onPageFinished(view: WebView, url: String) {
            super.onPageFinished(view, url)
            if (!isSurface) return
            statusChecks = 0
            statusView?.text = "正在打开插件页面…"
            statusView?.visibility = View.VISIBLE
            handler.removeCallbacks(statusPoll)
            handler.postDelayed(statusPoll, 300)
        }
    }

    private fun openExternal(uri: Uri): Boolean {
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, uri))
            true
        } catch (_: Throwable) {
            true
        }
    }

    private fun decodeJavascriptString(raw: String?): String? {
        if (raw == null || raw == "null") return null
        return try {
            (JSONTokener(raw).nextValue() as? String)
        } catch (_: Throwable) {
            null
        }
    }

    private fun showStatus(message: String) {
        statusView?.text = message
        statusView?.visibility = View.VISIBLE
    }

    private fun hideStatus() {
        statusView?.visibility = View.GONE
    }

    @Suppress("DEPRECATION")
    override fun onBackPressed() {
        if (isSurface) {
            // The surface is a single plugin page; the auth redirect can leave
            // a token URL in WebView history, so back always closes it.
            finish()
            return
        }
        val view = webView
        if (view != null && view.canGoBack()) {
            view.goBack()
        } else {
            super.onBackPressed()
        }
    }

    override fun onPause() {
        handler.removeCallbacks(statusPoll)
        webView?.onPause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        webView?.onResume()
    }

    override fun onDestroy() {
        handler.removeCallbacks(statusPoll)
        webView?.destroy()
        webView = null
        statusView = null
        super.onDestroy()
    }

    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_TITLE = "title"
        const val EXTRA_BADGE = "badge"
        const val EXTRA_DEBUG = "debug"
    }
}
