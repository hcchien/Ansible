package io.trisaura.ansible_node

import android.app.Dialog
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID

class AndroidMyDataDownloader(private val activity: MainActivity) {
    companion object {
        private const val TRUSTED_HOST = "mydata.nat.gov.tw"
        private const val MAXIMUM_BYTES = 25 * 1024 * 1024
        val allowedDocuments = mapOf(
            "mydata-income" to "personal/detail/API.syWqjr4flJ",
            "mydata-labor-insurance" to "personal/detail/API.UZQkKbsOpz",
            "mydata-health-insurance" to "personal/detail/API.zH584wn59r",
            "mydata-nhi-premium" to "personal/detail/API.1qIr0nM0BT",
            "mydata-tax-cert" to "personal/detail/API.TeV2Md7SIx",
            "mydata-labor-pension" to "personal/detail/API.yqkllwwTYl",
            "mydata-land" to "personal/detail/API.KvvyRZSc5K",
            "mydata-household" to "personal/detail/API.UDauDOLyZg",
        )
    }

    private val scratch = File(activity.noBackupFilesDir, "MyDataDownloadScratch")
    private val sessions = mutableMapOf<String, File>()
    private var dialog: Dialog? = null

    fun isAvailable(): Boolean = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WebView.getCurrentWebViewPackage() != null
        } else {
            true
        }
    } catch (_: Throwable) {
        false
    }

    fun cleanup(sessionId: String) {
        sessions.remove(sessionId)?.delete()
        if (scratch.listFiles().isNullOrEmpty()) scratch.delete()
    }

    fun start(arguments: Map<*, *>?, result: MethodChannel.Result) {
        val documentId = arguments?.get("document_id") as? String
        val itemPath = arguments?.get("item_path") as? String
        if (documentId == null || itemPath == null || allowedDocuments[documentId] != itemPath) {
            result.error("invalid_arguments", "Unsupported MyData document.", null)
            return
        }
        if (dialog != null) {
            result.error("download_in_progress", "A MyData download is already open.", null)
            return
        }
        scratch.deleteRecursively()
        if (!scratch.mkdirs() && !scratch.isDirectory) {
            result.error("mydata_download_failed", "Could not prepare protected download storage.", null)
            return
        }

        val webView = WebView(activity)
        val close = Button(activity).apply { text = "Close" }
        val layout = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            addView(close, LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ))
            addView(webView, LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            ))
        }
        val sheet = Dialog(activity, android.R.style.Theme_DeviceDefault_Light_NoActionBar_Fullscreen)
        dialog = sheet
        var completed = false
        fun finish(value: Map<String, Any>?, code: String? = null) {
            if (completed) return
            completed = true
            dialog = null
            webView.stopLoading()
            webView.destroy()
            sheet.dismiss()
            if (code == null) result.success(value)
            else result.error(code, "The MyData download did not complete.", null)
        }
        close.setOnClickListener {
            scratch.deleteRecursively()
            finish(null)
        }
        sheet.setOnCancelListener {
            scratch.deleteRecursively()
            finish(null)
        }
        sheet.setContentView(layout)

        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = android.webkit.WebSettings.MIXED_CONTENT_NEVER_ALLOW
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) safeBrowsingEnabled = true
        }
        webView.webChromeClient = WebChromeClient()
        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val url = request.url
                if (url.scheme.equals("mobilemoica", ignoreCase = true)) {
                    try {
                        activity.startActivity(Intent(Intent.ACTION_VIEW, url))
                    } catch (_: Throwable) {
                        // The Flutter screen already explains that the companion app is required.
                    }
                    return true
                }
                return !url.scheme.equals("https", ignoreCase = true)
            }

            @Suppress("DEPRECATION")
            override fun shouldOverrideUrlLoading(view: WebView, url: String): Boolean {
                val parsed = Uri.parse(url)
                return if (parsed.scheme.equals("mobilemoica", ignoreCase = true)) {
                    try { activity.startActivity(Intent(Intent.ACTION_VIEW, parsed)) } catch (_: Throwable) {}
                    true
                } else {
                    !parsed.scheme.equals("https", ignoreCase = true)
                }
            }

            override fun onReceivedSslError(
                view: WebView,
                handler: SslErrorHandler,
                error: android.net.http.SslError,
            ) {
                handler.cancel()
            }
        }
        webView.setDownloadListener { url, userAgent, _, _, declaredLength ->
            val parsed = Uri.parse(url)
            val port = parsed.port
            if (!parsed.scheme.equals("https", ignoreCase = true) ||
                !parsed.host.equals(TRUSTED_HOST, ignoreCase = true) ||
                (port != -1 && port != 443) ||
                declaredLength > MAXIMUM_BYTES
            ) {
                scratch.deleteRecursively()
                finish(null, "untrusted_download")
                return@setDownloadListener
            }
            val cookie = CookieManager.getInstance().getCookie(url)
            Thread {
                try {
                    val connection = URL(url).openConnection() as HttpURLConnection
                    connection.instanceFollowRedirects = false
                    connection.connectTimeout = 15_000
                    connection.readTimeout = 30_000
                    connection.setRequestProperty("User-Agent", userAgent)
                    if (!cookie.isNullOrBlank()) connection.setRequestProperty("Cookie", cookie)
                    connection.connect()
                    val finalUrl = connection.url
                    val finalPort = finalUrl.port
                    if (connection.responseCode !in 200..299 ||
                        finalUrl.protocol.lowercase() != "https" ||
                        finalUrl.host.lowercase() != TRUSTED_HOST ||
                        (finalPort != -1 && finalPort != 443) ||
                        connection.contentLengthLong > MAXIMUM_BYTES
                    ) {
                        throw IllegalStateException("Untrusted MyData response")
                    }
                    val sessionId = UUID.randomUUID().toString()
                    val destination = File(scratch, "$sessionId.download")
                    connection.inputStream.use { input ->
                        destination.outputStream().use { output ->
                            val buffer = ByteArray(16 * 1024)
                            var total = 0L
                            while (true) {
                                val count = input.read(buffer)
                                if (count < 0) break
                                total += count
                                if (total > MAXIMUM_BYTES) throw IllegalStateException("Download too large")
                                output.write(buffer, 0, count)
                            }
                            output.flush()
                            if (total == 0L) throw IllegalStateException("Empty download")
                        }
                    }
                    sessions[sessionId] = destination
                    activity.runOnUiThread {
                        finish(mapOf(
                            "session_id" to sessionId,
                            "document_id" to documentId,
                            "file_path" to destination.absolutePath,
                            "source_origin" to "https://mydata.nat.gov.tw",
                        ))
                    }
                } catch (_: Throwable) {
                    scratch.deleteRecursively()
                    activity.runOnUiThread { finish(null, "mydata_download_failed") }
                }
            }.start()
        }
        sheet.show()
        webView.loadUrl("https://mydata.nat.gov.tw/$itemPath")
    }
}
