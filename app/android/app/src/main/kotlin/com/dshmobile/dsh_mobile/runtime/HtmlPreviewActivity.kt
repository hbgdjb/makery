package com.dshmobile.dsh_mobile.runtime

import android.app.Activity
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.MimeTypeMap
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import java.io.ByteArrayInputStream
import java.io.File
import java.util.Locale

/**
 * Renders one workspace HTML file from the phone's local DSH runtime.
 *
 * The file and every relative CSS/JS/image stay inside the session workspace:
 * [CustomSchemeHost] is intercepted by [previewClient] and mapped to a
 * canonical file below [rootCanonical]. The WebView has no file/content
 * access, no JavaScript bridge, and the HTML response carries a restrictive
 * CSP, so agent-authored pages cannot read other app-private files or send
 * workspace data out.
 */
class HtmlPreviewActivity : Activity() {
    companion object {
        const val EXTRA_ROOT = "root"
        const val EXTRA_PATH = "path"
        const val EXTRA_TITLE = "title"

        private const val HOST = "dsh-preview.local"
        private const val ORIGIN = "https://$HOST"
        private const val MAX_MAIN_BYTES = 8L * 1024 * 1024
        private const val CSP = "default-src 'none'; " +
            "script-src 'unsafe-inline' https://dsh-preview.local; " +
            "style-src 'unsafe-inline' https://dsh-preview.local; " +
            "img-src https://dsh-preview.local data: blob:; " +
            "font-src https://dsh-preview.local data:; " +
            "media-src https://dsh-preview.local data:; " +
            "connect-src 'none'; " +
            "frame-src 'none'; child-src 'none'; " +
            "base-uri 'none'; form-action 'none'"
    }

    private var webView: WebView? = null
    private var progress: ProgressBar? = null
    private var statusView: TextView? = null
    private var rootDir: File? = null
    private var rootCanonical: String = ""
    private var relativePath: String = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val rootValue = intent.getStringExtra(EXTRA_ROOT)?.trim().orEmpty()
        val pathValue = intent.getStringExtra(EXTRA_PATH)?.trim().orEmpty()
        val title = intent.getStringExtra(EXTRA_TITLE)?.trim().orEmpty()
            .ifEmpty { File(pathValue).name }
        val root = File(rootValue)
        val safePath = safeRelative(pathValue)
        if (rootValue.isEmpty() || safePath == null) {
            finishWithError("无效的预览路径")
            return
        }
        val canonicalRoot = try {
            root.canonicalFile
        } catch (_: Throwable) {
            finishWithError("无法读取工作区目录")
            return
        }
        if (!canonicalRoot.isDirectory) {
            finishWithError("工作区目录不存在")
            return
        }
        rootDir = canonicalRoot
        rootCanonical = canonicalRoot.path
        relativePath = safePath
        val target = try {
            File(canonicalRoot, safePath).canonicalFile
        } catch (_: Throwable) {
            finishWithError("无法解析文件路径")
            return
        }
        if (!withinRoot(target)) {
            finishWithError("文件不在当前工作区内")
            return
        }
        if (!target.isFile) {
            finishWithError("文件不存在或不是普通文件")
            return
        }

        val debuggable = (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (debuggable) WebView.setWebContentsDebuggingEnabled(true)

        val rootLayout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.WHITE)
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }
        rootLayout.addView(buildToolbar(title))
        val bar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            isIndeterminate = false
            max = 100
            progress = 0
            progressTintList = ColorStateList.valueOf(Color.BLACK)
            visibility = View.VISIBLE
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(2),
            )
        }
        progress = bar
        rootLayout.addView(bar)

        val status = TextView(this).apply {
            textSize = 13f
            setTextColor(0xFF6B7280.toInt())
            gravity = Gravity.CENTER
            setPadding(dp(24), dp(24), dp(24), dp(24))
            visibility = View.GONE
        }
        statusView = status
        rootLayout.addView(status)

        val view = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            )
            setBackgroundColor(Color.WHITE)
            settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                databaseEnabled = true
                allowFileAccess = false
                allowContentAccess = false
                allowFileAccessFromFileURLs = false
                allowUniversalAccessFromFileURLs = false
                javaScriptCanOpenWindowsAutomatically = false
                setSupportMultipleWindows(false)
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                mediaPlaybackRequiresUserGesture = true
                loadWithOverviewMode = true
                useWideViewPort = true
                builtInZoomControls = true
                displayZoomControls = false
            }
            webViewClient = previewClient()
            webChromeClient = object : WebChromeClient() {
                override fun onProgressChanged(view: WebView, newProgress: Int) {
                    this@HtmlPreviewActivity.progress?.progress = newProgress
                    this@HtmlPreviewActivity.progress?.visibility =
                        if (newProgress >= 100) View.GONE else View.VISIBLE
                }
            }
        }
        webView = view
        rootLayout.addView(view)
        setContentView(rootLayout)
        loadMainDocument(view, canonicalRoot, relativePath)
    }

    /**
     * Load the main document as a data URL with the preview origin as its base.
     *
     * Some WebView builds do not invoke `shouldInterceptRequest` for the very
     * first main-frame URL of a synthetic https host. Loading the bytes with an
     * explicit base keeps the first paint reliable; relative CSS/JS/images are
     * still requested against the preview origin and checked by [serve].
     */
    private fun loadMainDocument(view: WebView, root: File, relative: String) {
        val file = try {
            File(root, relative).canonicalFile
        } catch (_: Throwable) {
            showError("无法读取网页文件")
            return
        }
        if (!withinRoot(file) || !file.isFile) {
            showError("文件不在当前工作区内")
            return
        }
        if (file.length() > MAX_MAIN_BYTES) {
            showError("网页文件过大，无法预览")
            return
        }
        val html = try {
            file.readText(Charsets.UTF_8)
        } catch (_: Throwable) {
            showError("网页文件不是有效的 UTF-8 文本")
            return
        }
        val parent = relative.substringBeforeLast('/', "")
        val base = if (parent.isEmpty()) "$ORIGIN/" else "$ORIGIN/$parent/"
        view.loadDataWithBaseURL(
            base,
            injectCsp(html),
            "text/html",
            "utf-8",
            null,
        )
    }

    private fun injectCsp(html: String): String {
        val meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"$CSP\">"
        val head = Regex("<head(?:\\s[^>]*)?>", RegexOption.IGNORE_CASE).find(html)
        if (head != null) {
            val at = head.range.last + 1
            return html.substring(0, at) + meta + html.substring(at)
        }
        val htmlTag = Regex("<html(?:\\s[^>]*)?>", RegexOption.IGNORE_CASE).find(html)
        if (htmlTag != null) {
            val at = htmlTag.range.last + 1
            return html.substring(0, at) + "<head>$meta</head>" + html.substring(at)
        }
        return "$meta$html"
    }

    private fun buildToolbar(title: String): View {
        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.WHITE)
            setPadding(dp(4), dp(6), dp(6), dp(6))
        }
        val back = Button(this).apply {
            text = "‹"
            textSize = 26f
            setTextColor(Color.BLACK)
            setBackgroundColor(Color.TRANSPARENT)
            minWidth = 0
            minimumWidth = 0
            setPadding(dp(10), 0, dp(10), dp(2))
            setOnClickListener { finish() }
        }
        bar.addView(back)
        val titleView = TextView(this).apply {
            text = title
            textSize = 16f
            setTextColor(Color.BLACK)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        bar.addView(titleView)
        val reload = Button(this).apply {
            text = "刷新"
            textSize = 13f
            setTextColor(0xFF6B7280.toInt())
            setBackgroundColor(Color.TRANSPARENT)
            minWidth = 0
            minimumWidth = 0
            setOnClickListener { webView?.reload() }
        }
        bar.addView(reload)
        return bar
    }

    private fun previewClient(): WebViewClient {
        return object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView,
                request: WebResourceRequest,
            ): Boolean {
                val uri = request.url
                val scheme = uri.scheme?.lowercase(Locale.ROOT).orEmpty()
                if ((scheme == "http" || scheme == "https") && uri.host == HOST) {
                    // A same-origin link to another HTML document is loaded
                    // through the same data-URL entry point. The first
                    // main-frame request of a synthetic https host is not
                    // intercepted on every WebView build, so relying on
                    // shouldInterceptRequest here would risk a blank page.
                    val relative = uri.pathSegments
                        .filter { it.isNotEmpty() }
                        .joinToString("/")
                    val root = rootDir
                    if (root != null && uri.fragment == null && isHtmlRelative(relative)) {
                        loadMainDocument(view, root, relative)
                        return true
                    }
                    return false
                }
                if (scheme == "http" || scheme == "https") {
                    openExternal(uri)
                    return true
                }
                // file:, content:, intent:, javascript: and everything else
                // stay blocked inside the preview.
                return true
            }

            override fun shouldInterceptRequest(
                view: WebView,
                request: WebResourceRequest,
            ): WebResourceResponse? {
                val uri = request.url
                val scheme = uri.scheme?.lowercase(Locale.ROOT).orEmpty()
                if (scheme == "https" && uri.host == HOST) {
                    return serve(uri, request.isForMainFrame)
                }
                if (scheme == "http" || scheme == "https") {
                    return blocked()
                }
                return null
            }

            override fun onReceivedError(
                view: WebView,
                request: WebResourceRequest,
                error: android.webkit.WebResourceError,
            ) {
                if (request.isForMainFrame) {
                    showError("无法打开网页：${error.description}")
                }
            }

            override fun onReceivedHttpError(
                view: WebView,
                request: WebResourceRequest,
                errorResponse: WebResourceResponse,
            ) {
                if (request.isForMainFrame) {
                    showError("无法打开网页：HTTP ${errorResponse.statusCode}")
                }
            }
        }
    }

    private fun serve(uri: Uri, mainFrame: Boolean): WebResourceResponse {
        val root = rootDir ?: return blocked()
        val segments = uri.pathSegments.filter { it.isNotEmpty() }
        if (segments.isEmpty() || segments.any { it == "." || it == ".." }) {
            return notFound()
        }
        val relative = segments.joinToString("/")
        val target = try {
            File(root, relative).canonicalFile
        } catch (_: Throwable) {
            return notFound()
        }
        if (!withinRoot(target) || !target.isFile) return notFound()
        val name = target.name
        val extension = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
        val html = extension == "html" || extension == "htm"
        val mime = mimeOf(extension)
        val headers = mutableMapOf(
            "Cache-Control" to "no-store",
            "X-Content-Type-Options" to "nosniff",
        )
        if (html) {
            headers["Content-Security-Policy"] = CSP
        }
        val charset = if (mime.startsWith("text/") || mime == "application/javascript" ||
            mime == "application/json" || mime == "image/svg+xml"
        ) "utf-8" else null
        return try {
            WebResourceResponse(
                mime,
                charset,
                200,
                "OK",
                headers,
                target.inputStream(),
            )
        } catch (_: Throwable) {
            if (mainFrame) notFound() else blocked()
        }
    }

    private fun mimeOf(extension: String): String {
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)?.let { return it }
        return when (extension) {
            "html", "htm" -> "text/html"
            "css" -> "text/css"
            "js", "mjs" -> "application/javascript"
            "json" -> "application/json"
            "svg" -> "image/svg+xml"
            "txt", "md" -> "text/plain"
            "woff" -> "font/woff"
            "woff2" -> "font/woff2"
            "ttf" -> "font/ttf"
            "otf" -> "font/otf"
            "wasm" -> "application/wasm"
            else -> "application/octet-stream"
        }
    }

    private fun blocked(): WebResourceResponse {
        return WebResourceResponse(
            "text/plain",
            "utf-8",
            403,
            "Forbidden",
            mapOf("Cache-Control" to "no-store"),
            ByteArrayInputStream("blocked".toByteArray()),
        )
    }

    private fun notFound(): WebResourceResponse {
        return WebResourceResponse(
            "text/plain",
            "utf-8",
            404,
            "Not Found",
            mapOf("Cache-Control" to "no-store"),
            ByteArrayInputStream("not found".toByteArray()),
        )
    }

    private fun showError(message: String) {
        statusView?.apply {
            text = message
            visibility = View.VISIBLE
        }
        webView?.visibility = View.GONE
        progress?.visibility = View.GONE
    }

    private fun finishWithError(message: String) {
        val text = TextView(this).apply {
            text = message
            textSize = 14f
            setTextColor(Color.BLACK)
            gravity = Gravity.CENTER
            setPadding(dp(24), dp(24), dp(24), dp(24))
        }
        setContentView(text)
    }

    private fun openExternal(uri: Uri) {
        try {
            startActivity(Intent(Intent.ACTION_VIEW, uri))
        } catch (_: Throwable) {
            // No browser installed; keep the preview on its current page.
        }
    }

    private fun isHtmlRelative(relative: String): Boolean {
        val lower = relative.lowercase(Locale.ROOT)
        return lower.endsWith(".html") || lower.endsWith(".htm") || lower.endsWith(".xhtml")
    }

    private fun safeRelative(value: String): String? {
        val text = value.trim().replace('\\', '/')
        if (text.isEmpty() || text.startsWith("/") || text.contains('\u0000')) return null
        val segments = text.split('/').filter { it.isNotEmpty() }
        if (segments.isEmpty()) return null
        if (segments.any { it == "." || it == ".." }) return null
        return segments.joinToString("/")
    }

    private fun withinRoot(target: File): Boolean {
        val path = target.path
        if (rootCanonical.isEmpty()) return false
        return path == rootCanonical || path.startsWith(rootCanonical + File.separator)
    }

    private fun dp(value: Int): Int {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics,
        ).toInt()
    }

    override fun onPause() {
        webView?.onPause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        webView?.onResume()
    }

    override fun onDestroy() {
        webView?.let { view ->
            (view.parent as? ViewGroup)?.removeView(view)
            view.stopLoading()
            view.destroy()
        }
        webView = null
        super.onDestroy()
    }

    override fun onBackPressed() {
        val view = webView
        if (view != null && view.canGoBack()) {
            view.goBack()
        } else {
            super.onBackPressed()
        }
    }
}
