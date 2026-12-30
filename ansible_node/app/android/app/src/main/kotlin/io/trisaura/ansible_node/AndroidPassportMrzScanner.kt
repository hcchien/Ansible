package io.trisaura.ansible_node

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.MediaStore
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.fragment.app.FragmentActivity
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * One-shot, on-device passport MRZ capture for the `elix/passport_mrz` channel,
 * mirroring ios/Runner/PassportMRZScanner.swift:
 *
 *   * `scan` opens the system camera, runs on-device text recognition (ML Kit,
 *     bundled Latin model, no network) and returns the recognized lines joined
 *     by "\n". Dart performs TD3 normalization and ICAO check-digit validation.
 *   * Errors use the same codes as iOS: mrz_scan_busy, camera_unavailable,
 *     mrz_scan_cancelled, mrz_image_invalid, mrz_ocr_failed, plus
 *     camera_permission_denied when the user refuses the CAMERA permission.
 *
 * The captured photo is written to the app cache and deleted as soon as
 * recognition finishes (success or failure); raw MRZ text is never logged.
 */
class AndroidPassportMrzScanner(private val activity: FragmentActivity) {
    private var pending: MethodChannel.Result? = null
    private var photoFile: File? = null
    private var photoUri: Uri? = null

    private val permissionLauncher: ActivityResultLauncher<String> =
        activity.registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            if (granted) {
                launchCamera()
            } else {
                finish(error = "camera_permission_denied" to "Camera permission was denied.")
            }
        }

    private val cameraLauncher: ActivityResultLauncher<Uri> =
        activity.registerForActivityResult(ActivityResultContracts.TakePicture()) { saved ->
            onPhotoTaken(saved)
        }

    fun scan(result: MethodChannel.Result) {
        if (pending != null) {
            result.error("mrz_scan_busy", "An MRZ scan is already active.", null)
            return
        }
        val cameraIntent = Intent(MediaStore.ACTION_IMAGE_CAPTURE)
        if (cameraIntent.resolveActivity(activity.packageManager) == null) {
            result.error("camera_unavailable", "Camera is unavailable.", null)
            return
        }
        pending = result
        if (ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            launchCamera()
        } else {
            try {
                permissionLauncher.launch(Manifest.permission.CAMERA)
            } catch (_: Exception) {
                finish(error = "camera_unavailable" to "Camera permission could not be requested.")
            }
        }
    }

    private fun launchCamera() {
        try {
            val dir = File(activity.cacheDir, CACHE_DIR).apply { mkdirs() }
            // Remove leftovers from a previous scan interrupted by process death.
            dir.listFiles()?.forEach { it.delete() }
            val file = File.createTempFile("mrz_", ".jpg", dir)
            val uri = FileProvider.getUriForFile(activity, activity.packageName + AUTHORITY_SUFFIX, file)
            photoFile = file
            photoUri = uri
            cameraLauncher.launch(uri)
        } catch (_: Exception) {
            finish(error = "camera_unavailable" to "Camera could not be opened.")
        }
    }

    private fun onPhotoTaken(saved: Boolean) {
        if (pending == null) {
            deletePhoto()
            return
        }
        val file = photoFile
        val uri = photoUri
        if (!saved) {
            finish(error = "mrz_scan_cancelled" to "MRZ scan cancelled.")
            return
        }
        if (file == null || uri == null || !file.exists() || file.length() == 0L) {
            finish(error = "mrz_image_invalid" to "Camera image is unavailable.")
            return
        }
        val image = try {
            InputImage.fromFilePath(activity, uri)
        } catch (_: Exception) {
            finish(error = "mrz_image_invalid" to "Camera image is unavailable.")
            return
        }
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        recognizer.process(image)
            .addOnSuccessListener { text ->
                val lines = text.textBlocks
                    .flatMap { block -> block.lines }
                    .sortedWith(compareBy({ it.boundingBox?.top ?: 0 }, { it.boundingBox?.left ?: 0 }))
                    .map { it.text }
                finish(value = lines.joinToString("\n"))
            }
            .addOnFailureListener {
                finish(error = "mrz_ocr_failed" to "MRZ text recognition failed.")
            }
            .addOnCompleteListener { recognizer.close() }
    }

    private fun finish(value: String? = null, error: Pair<String, String>? = null) {
        val result = pending
        pending = null
        deletePhoto()
        if (result == null) return
        if (error != null) {
            result.error(error.first, error.second, null)
        } else {
            result.success(value ?: "")
        }
    }

    private fun deletePhoto() {
        photoFile?.delete()
        photoFile = null
        photoUri = null
    }

    /** Called when the Flutter engine detaches; releases any waiting Dart call. */
    fun dispose() {
        finish(error = "mrz_scan_cancelled" to "MRZ scan cancelled.")
    }

    companion object {
        const val CACHE_DIR = "passport_mrz"
        const val AUTHORITY_SUFFIX = ".mrz_fileprovider"
    }
}
