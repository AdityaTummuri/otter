package io.github.adityatummuri.otter

import java.net.URI

/** Validation and normalization of the user-entered Otter URL (pure Kotlin, unit tested). */
object OtterUrl {
    sealed class Result {
        data class Ok(val url: String) : Result()
        data class Error(val reason: Reason) : Result()
    }

    enum class Reason { EMPTY, INVALID, NOT_HTTPS, NO_HOST, HAS_CREDENTIALS }

    fun normalize(input: String): Result {
        val trimmed = input.trim()
        if (trimmed.isEmpty()) return Result.Error(Reason.EMPTY)

        val withScheme = if ("://" in trimmed) trimmed else "https://$trimmed"
        val uri = try {
            URI(withScheme)
        } catch (e: Exception) {
            return Result.Error(Reason.INVALID)
        }

        // Basic Auth credentials must never travel over plain HTTP.
        if (!uri.scheme.equals("https", ignoreCase = true)) return Result.Error(Reason.NOT_HTTPS)
        if (uri.rawUserInfo != null) return Result.Error(Reason.HAS_CREDENTIALS)
        val host = uri.host?.lowercase() ?: return Result.Error(Reason.NO_HOST)

        val port = if (uri.port == -1 || uri.port == 443) "" else ":${uri.port}"
        val path = uri.rawPath.takeUnless { it.isNullOrEmpty() } ?: "/"
        val query = uri.rawQuery?.let { "?$it" } ?: ""
        return Result.Ok("https://$host$port$path$query")
    }

    fun hostOf(url: String): String? = try {
        URI(url).host?.lowercase()
    } catch (e: Exception) {
        null
    }
}
