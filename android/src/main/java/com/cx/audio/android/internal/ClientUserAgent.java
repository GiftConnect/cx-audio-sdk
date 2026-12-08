package com.cx.audio.android.internal;

import android.content.Context;
import android.webkit.WebSettings;

import java.util.Collections;
import java.util.Map;

public final class ClientUserAgent {
    private ClientUserAgent() {
    }

    public static String platformDefault() {
        return System.getProperty("http.agent", "").trim();
    }

    public static String forContext(Context context) {
        try {
            String userAgent = WebSettings.getDefaultUserAgent(context);
            if (userAgent != null && !userAgent.trim().isEmpty()) {
                return userAgent;
            }
        } catch (RuntimeException webViewUnavailable) {
            // Use the platform HTTP user agent when WebView is unavailable.
        }
        return platformDefault();
    }

    public static Map<String, String> headers(String userAgent) {
        return userAgent.isEmpty()
                ? Collections.emptyMap()
                : Collections.singletonMap("User-Agent", userAgent);
    }
}
