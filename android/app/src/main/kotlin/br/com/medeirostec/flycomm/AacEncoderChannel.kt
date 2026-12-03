package br.com.medeirostec.flycomm

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * AAC-LC encoder behind the `flycomm/aac` method channel.
 *
 * One session is one speech burst: `start` opens a MediaCodec, `encode` feeds it
 * 16-bit little-endian mono PCM, and `finish` signals end of stream, drains and
 * releases it. Every call returns the raw access units the codec produced so
 * far, without ADTS (the Dart side adds the header and cuts the segments).
 * A call may return an empty list: the codec has latency.
 *
 * All codec work runs on a private thread, in call order, and the reply goes
 * back on the main thread. The codec-specific data buffer
 * (`BUFFER_FLAG_CODEC_CONFIG`) is dropped: it is the AudioSpecificConfig, not
 * audio.
 */
class AacEncoderChannel(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val thread = HandlerThread("flycomm-aac").apply { start() }
    private val worker = Handler(thread.looper)
    private val main = Handler(Looper.getMainLooper())

    // Touched only on the worker thread.
    private var codec: MediaCodec? = null
    private var presentationTimeUs = 0L
    private var sampleRate = 16_000

    init {
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        worker.post {
            releaseCodec()
            thread.quitSafely()
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        // Read the arguments on the calling thread, run the codec on ours.
        when (call.method) {
            "start" -> {
                val bitRate = call.argument<Int>("bitRate")
                val sampleRate = call.argument<Int>("sampleRate")
                if (bitRate == null || sampleRate == null) {
                    result.error("aac", "start needs bitRate and sampleRate", null)
                    return
                }
                run(result) {
                    startCodec(bitRate, sampleRate)
                    null
                }
            }
            "encode" -> {
                val pcm = call.arguments as? ByteArray
                if (pcm == null) {
                    result.error("aac", "encode needs a byte array of PCM", null)
                    return
                }
                run(result) { encode(pcm) }
            }
            "finish" -> run(result) { finish() }
            else -> result.notImplemented()
        }
    }

    private fun run(result: MethodChannel.Result, block: () -> List<ByteArray>?) {
        worker.post {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (e: Exception) {
                // A codec that threw is not reusable; the next start opens a new one.
                releaseCodec()
                Log.e(TAG, "AAC encoder failed", e)
                main.post { result.error("aac", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun startCodec(bitRate: Int, sampleRate: Int) {
        releaseCodec()

        val format = MediaFormat.createAudioFormat(MIME, sampleRate, 1).apply {
            setInteger(
                MediaFormat.KEY_AAC_PROFILE,
                MediaCodecInfo.CodecProfileLevel.AACObjectLC,
            )
            setInteger(MediaFormat.KEY_BIT_RATE, bitRate)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, MAX_INPUT_SIZE)
        }

        val created = MediaCodec.createEncoderByType(MIME)
        try {
            created.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            created.start()
        } catch (e: Exception) {
            created.release()
            throw e
        }
        codec = created
        presentationTimeUs = 0L
        this.sampleRate = sampleRate

        // Spec of 2026-12-03, section 11, test 1: which encoder, and whether it
        // honours the bit rate. The AOSP encoder changes the rate on its own and
        // only says so in logcat ("Requested bitrate ... unsupported").
        Log.i(TAG, "AAC encoder: ${created.name}, requested bit rate $bitRate bps, $sampleRate Hz")
        try {
            val range = created.codecInfo
                .getCapabilitiesForType(MIME)
                .audioCapabilities
                ?.bitrateRange
            Log.i(TAG, "AAC encoder ${created.name} supports bit rates $range")
        } catch (e: Exception) {
            Log.w(TAG, "Could not read the encoder bit rate range", e)
        }
    }

    private fun encode(pcm: ByteArray): List<ByteArray> {
        val active = codec ?: throw IllegalStateException("encode before start")
        val out = ArrayList<ByteArray>()
        var offset = 0
        val deadline = SystemClock.elapsedRealtime() + CALL_TIMEOUT_MS

        while (offset < pcm.size) {
            val index = active.dequeueInputBuffer(INPUT_WAIT_US)
            if (index < 0) {
                // No free input buffer: the codec is waiting for us to take its
                // output. Drain, then ask again.
                drain(active, out, 0L)
                check(SystemClock.elapsedRealtime() < deadline) { "AAC encoder stalled" }
                continue
            }
            val buffer = active.getInputBuffer(index)
                ?: throw IllegalStateException("no input buffer $index")
            buffer.clear()
            val size = minOf(buffer.remaining(), pcm.size - offset)
            buffer.put(pcm, offset, size)
            active.queueInputBuffer(index, 0, size, presentationTimeUs, 0)
            presentationTimeUs += microsecondsOfPcm(size)
            offset += size
            drain(active, out, 0L)
        }
        return out
    }

    private fun finish(): List<ByteArray> {
        val active = codec ?: return emptyList()
        val out = ArrayList<ByteArray>()
        val deadline = SystemClock.elapsedRealtime() + CALL_TIMEOUT_MS

        try {
            // Queue the end-of-stream marker, draining while waiting for a buffer.
            while (true) {
                val index = active.dequeueInputBuffer(INPUT_WAIT_US)
                if (index >= 0) {
                    active.queueInputBuffer(
                        index, 0, 0, presentationTimeUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                    )
                    break
                }
                drain(active, out, 0L)
                check(SystemClock.elapsedRealtime() < deadline) { "AAC encoder stalled" }
            }

            // Drain until the codec reports the end of the stream.
            while (!drain(active, out, INPUT_WAIT_US)) {
                check(SystemClock.elapsedRealtime() < deadline) { "AAC encoder never reached end of stream" }
            }
        } finally {
            releaseCodec()
        }
        return out
    }

    /**
     * Moves every output buffer that is ready into [out], waiting up to
     * [timeoutUs] for the first one. Returns true once the end-of-stream buffer
     * has been seen.
     */
    private fun drain(active: MediaCodec, out: MutableList<ByteArray>, timeoutUs: Long): Boolean {
        val info = MediaCodec.BufferInfo()
        var wait = timeoutUs
        while (true) {
            val index = active.dequeueOutputBuffer(info, wait)
            wait = 0L
            when {
                index == MediaCodec.INFO_TRY_AGAIN_LATER -> return false
                index < 0 -> continue // format or buffers changed: nothing to take
                else -> {
                    val isConfig = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                    if (!isConfig && info.size > 0) {
                        val buffer = active.getOutputBuffer(index)
                            ?: throw IllegalStateException("no output buffer $index")
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        val unit = ByteArray(info.size)
                        buffer.get(unit)
                        out.add(unit)
                    }
                    active.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return true
                }
            }
        }
    }

    private fun releaseCodec() {
        val old = codec ?: return
        codec = null
        try {
            old.stop()
        } catch (e: Exception) {
            Log.w(TAG, "Stopping the AAC encoder failed", e)
        }
        try {
            old.release()
        } catch (e: Exception) {
            Log.w(TAG, "Releasing the AAC encoder failed", e)
        }
    }

    // 16-bit mono: two bytes per sample. Timestamps only order the buffers.
    private fun microsecondsOfPcm(bytes: Int): Long =
        (bytes / 2).toLong() * 1_000_000L / sampleRate

    companion object {
        const val CHANNEL_NAME = "flycomm/aac"
        private const val TAG = "FlycommAac"
        private const val MIME = MediaFormat.MIMETYPE_AUDIO_AAC

        // Larger than a chunk of PCM from `record`; chunks bigger than the input
        // buffer are sliced in encode() anyway.
        private const val MAX_INPUT_SIZE = 16 * 1024
        private const val INPUT_WAIT_US = 10_000L
        private const val CALL_TIMEOUT_MS = 5_000L
    }
}
