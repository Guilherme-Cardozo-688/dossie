package com.quiabovegano.dossie

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val executor = Executors.newSingleThreadExecutor()
    private val principal = Handler(Looper.getMainLooper())
    private var canal: MethodChannel? = null
    private var inicial: Map<String, String>? = null
    private var copiandoInicial = false
    private var aguardandoInicial: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
        val uri = if (savedInstanceState == null) uriDe(intent) else null
        if (uri != null) {
            copiandoInicial = true
            copiar(uri) { pdf ->
                copiandoInicial = false
                val aguardando = aguardandoInicial
                if (aguardando != null) {
                    aguardando.success(pdf)
                    aguardandoInicial = null
                } else {
                    inicial = pdf
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        canal = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dossie/pdf").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "inicial" -> if (copiandoInicial) {
                        aguardandoInicial = result
                    } else {
                        result.success(inicial)
                        inicial = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val uri = uriDe(intent) ?: return
        copiar(uri) { pdf -> if (pdf != null) canal?.invokeMethod("abrir", pdf) }
    }

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }

    private fun uriDe(intent: Intent?): Uri? = when (intent?.action) {
        Intent.ACTION_VIEW -> intent.data
        Intent.ACTION_SEND -> if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
        else -> null
    }?.takeIf { it.scheme == "content" }

    private fun copiar(uri: Uri, pronto: (Map<String, String>?) -> Unit) {
        executor.execute {
            val pdf = try {
                val pasta = File(cacheDir, "abertos").apply { mkdirs() }
                pasta.listFiles()?.forEach { it.delete() }
                val destino = File(pasta, "${System.currentTimeMillis()}.pdf")
                contentResolver.openInputStream(uri)?.use { entrada ->
                    destino.outputStream().use { entrada.copyTo(it) }
                } ?: throw IllegalStateException()
                mapOf("caminho" to destino.absolutePath, "nome" to nomeDe(uri))
            } catch (e: Exception) {
                null
            }
            principal.post { pronto(pdf) }
        }
    }

    private fun nomeDe(uri: Uri): String {
        val nome = try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
        } catch (e: Exception) {
            null
        }
        return nome ?: uri.lastPathSegment ?: "Documento"
    }
}
