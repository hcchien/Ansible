package io.trisaura.ansible_node

import android.Manifest
import android.app.Dialog
import android.content.pm.PackageManager
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraState
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.Observer
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.MethodChannel

/** CameraX preview only. The selected frame stays in memory until local OCR completes. */
internal class AndroidPassportMrzScanner(private val activity: FragmentActivity) :
    DefaultLifecycleObserver {
    private var active: Scan? = null
    private val permission = activity.registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        val scan = active ?: return@registerForActivityResult
        if (granted) scan.open() else scan.finish(error = "camera_permission_denied")
    }

    init {
        activity.lifecycle.addObserver(this)
    }

    fun scan(result: MethodChannel.Result) {
        if (active != null) {
            result.error("mrz_scan_busy", "An MRZ scan is already active.", null)
            return
        }
        val scan = Scan(result)
        active = scan
        try {
            if (ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) ==
                PackageManager.PERMISSION_GRANTED
            ) {
                scan.open()
            } else {
                permission.launch(Manifest.permission.CAMERA)
            }
        } catch (_: Exception) {
            scan.finish(error = "camera_unavailable")
        }
    }

    override fun onPause(owner: LifecycleOwner) {
        // The permission prompt can pause the host before a preview exists.
        active?.takeIf { it.opened }?.finish(error = "mrz_scan_cancelled")
    }

    override fun onStop(owner: LifecycleOwner) = dispose()

    fun dispose() {
        active?.finish(error = "mrz_scan_cancelled")
    }

    // All callbacks run on the main thread. A completed scan cannot reply to a later call.
    private inner class Scan(private val result: MethodChannel.Result) {
        private var dialog: Dialog? = null
        private var releasePreview: (() -> Unit)? = null
        val opened get() = dialog != null

        fun open() {
            try {
                val sheet = Dialog(activity, android.R.style.Theme_DeviceDefault_NoActionBar_Fullscreen)
                dialog = sheet
                sheet.window!!.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                sheet.setOnCancelListener { finish(error = "mrz_scan_cancelled") }
                val view = PreviewView(activity).apply {
                    implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                    isSaveEnabled = false
                }
                val capture = Button(activity).apply {
                    setText(R.string.scan_passport_mrz)
                    isEnabled = false
                    setOnClickListener {
                        isEnabled = false
                        recognize(view)
                    }
                }
                sheet.setContentView(LinearLayout(activity).apply {
                    orientation = LinearLayout.VERTICAL
                    addView(view, LinearLayout.LayoutParams(-1, 0, 1f))
                    addView(capture)
                    addView(Button(activity).apply {
                        setText(android.R.string.cancel)
                        setOnClickListener { sheet.cancel() }
                    })
                })
                sheet.show()
                val future = ProcessCameraProvider.getInstance(activity)
                future.addListener({
                    if (active !== this) return@addListener
                    try {
                        val provider = future.get()
                        val preview = Preview.Builder().build()
                        preview.setSurfaceProvider(view.surfaceProvider)
                        val camera = provider.bindToLifecycle(
                            activity, CameraSelector.DEFAULT_BACK_CAMERA, preview
                        )
                        val states = camera.cameraInfo.cameraState
                        val errors = Observer<CameraState> {
                            if (it.error != null) finish(error = "camera_unavailable")
                        }
                        val stream = Observer<PreviewView.StreamState> {
                            capture.isEnabled = it == PreviewView.StreamState.STREAMING
                        }
                        releasePreview = {
                            states.removeObserver(errors)
                            view.previewStreamState.removeObserver(stream)
                            provider.unbind(preview)
                        }
                        view.previewStreamState.observe(activity, stream)
                        states.observe(activity, errors)
                    } catch (_: Exception) {
                        finish(error = "camera_unavailable")
                    }
                }, ContextCompat.getMainExecutor(activity))
            } catch (_: Exception) {
                finish(error = "camera_unavailable")
            }
        }

        private fun recognize(view: PreviewView) {
            if (active !== this || releasePreview == null) return
            // PreviewView supplies a display-oriented snapshot, independent of CameraX buffers.
            val frame = runCatching { view.bitmap }.getOrNull()
                ?: return finish(error = "mrz_image_invalid")
            stopPreview()
            val recognizer = try {
                TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            } catch (_: Exception) {
                frame.recycle()
                return finish(error = "mrz_ocr_failed")
            }
            fun releaseFrame() {
                frame.recycle()
                recognizer.close()
            }
            try {
                recognizer.process(InputImage.fromBitmap(frame, 0)).addOnCompleteListener { task ->
                    releaseFrame()
                    if (active !== this) return@addOnCompleteListener
                    if (!task.isSuccessful) return@addOnCompleteListener finish(error = "mrz_ocr_failed")
                    val lines = task.result.textBlocks.flatMap { it.lines }
                        .sortedWith(compareBy({ it.boundingBox?.top }, { it.boundingBox?.left }))
                        .map { it.text }
                        .filter { it.count { c -> !c.isWhitespace() } >= 40 }
                    finish(value = lines.joinToString("\n"))
                }
            } catch (_: Exception) {
                releaseFrame()
                finish(error = "mrz_ocr_failed")
            }
        }

        private fun stopPreview() {
            releasePreview?.invoke()
            releasePreview = null
        }

        fun finish(value: String? = null, error: String? = null) {
            if (active !== this) return
            active = null
            stopPreview()
            dialog?.dismiss()
            dialog = null
            if (error == null) result.success(value)
            else result.error(error, "Passport scan did not complete.", null)
        }
    }
}
