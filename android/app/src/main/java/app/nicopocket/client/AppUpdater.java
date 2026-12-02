package app.nicopocket.client;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import androidx.core.content.FileProvider;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.URI;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HashSet;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import javax.net.ssl.HttpsURLConnection;

final class AppUpdater {
    private static final String REPO = "bata-san/NicoPocket";
    private static final String APK = "NicoPocket-android-arm64.apk";
    private static final String TAG = "v(0|[1-9][0-9]{0,5})\\.(0|[1-9][0-9]{0,5})\\.(0|[1-9][0-9]{0,5})";
    private static final long LIMIT = 100L * 1024 * 1024;
    private final Activity activity;
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    // Written and read on the UI thread.
    private boolean closed, busy;

    AppUpdater(Activity activity) {
        this.activity = activity;
    }

    void close() {
        closed = true;
        io.shutdownNow();
    }

    void handle(MethodCall call, MethodChannel.Result result) {
        if ("version".equals(call.method)) {
            try {
                result.success(installed().versionName);
            } catch (PackageManager.NameNotFoundException e) {
                result.error("identity", "Could not read installed version", null);
            }
            return;
        }
        if (!"downloadAndInstall".equals(call.method)) {
            result.notImplemented();
            return;
        }
        final String tag = call.argument("tag");
        final String expectedHash = call.argument("sha256");
        final Number size = call.argument("size");
        if (closed || busy || tag == null || !tag.matches(TAG)
                || expectedHash == null || !expectedHash.matches("[a-f0-9]{64}")
                || size == null || size.longValue() <= 0 || size.longValue() > LIMIT) {
            result.error("invalid", "Invalid update request", null);
            return;
        }
        if (Build.VERSION.SDK_INT >= 26 && !activity.getPackageManager().canRequestPackageInstalls()) {
            try {
                activity.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:" + activity.getPackageName())));
                result.success("allowSource");
            } catch (RuntimeException e) {
                result.error("installer", "Install permission not available", null);
            }
            return;
        }
        busy = true;
        io.execute(() -> {
            File folder = new File(activity.getCacheDir(), "nicopocket-update");
            File partial = null;
            try {
                if (!folder.isDirectory() && !folder.mkdirs()) throw new java.io.IOException();
                partial = File.createTempFile("pending-", ".apk", folder);
                download(tag, expectedHash, size.longValue(), partial);
                checkIdentity(partial, tag.substring(1));
                File verified = partial;
                activity.runOnUiThread(() -> {
                    busy = false;
                    if (closed || activity.isFinishing() || activity.isDestroyed()) {
                        verified.delete();
                        return;
                    }
                    try {
                        Uri uri = FileProvider.getUriForFile(activity,
                                activity.getPackageName() + ".updates", verified);
                        Intent install = new Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                        activity.startActivity(install);
                        result.success("installerOpened");
                    } catch (RuntimeException e) {
                        verified.delete();
                        result.error("installer", "System installer unavailable", null);
                    }
                });
                // Do not delete the validated APK while the installer is reading it.
                partial = null;
                File[] oldFiles = folder.listFiles();
                if (oldFiles != null) for (File file : oldFiles) {
                    if (file.getName().startsWith("pending-")
                            && System.currentTimeMillis() - file.lastModified() > 24L * 3600 * 1000) {
                        file.delete();
                    }
                }
            } catch (Exception e) {
                String code = e instanceof SecurityException ? "identity" : "download";
                activity.runOnUiThread(() -> {
                    busy = false;
                    if (!closed) result.error(code, "Update validation did not complete", null);
                });
            } finally {
                if (partial != null) partial.delete();
            }
        });
    }

    private static void download(String tag, String expectedHash, long size, File destination) throws Exception {
        URI url = URI.create("https://github.com/" + REPO + "/releases/download/" + tag + "/" + APK);
        long deadline = android.os.SystemClock.elapsedRealtime() + 180_000;
        for (int i = 0; i < 4; i++) {
            String host = url.getHost();
            if (!"https".equals(url.getScheme()) || url.getUserInfo() != null
                    || (url.getPort() != -1 && url.getPort() != 443)
                    || !("github.com".equals(host) || "release-assets.githubusercontent.com".equals(host)
                         || "objects.githubusercontent.com".equals(host))) {
                throw new java.io.IOException("Unexpected asset host");
            }
            HttpsURLConnection conn = (HttpsURLConnection) url.toURL().openConnection();
            conn.setInstanceFollowRedirects(false);
            conn.setConnectTimeout(12_000);
            conn.setReadTimeout(20_000);
            conn.setRequestProperty("User-Agent", "NicoPocket Android");
            conn.setRequestProperty("Accept-Encoding", "identity");
            try {
                int status = conn.getResponseCode();
                if (status == 301 || status == 302 || status == 303 || status == 307 || status == 308) {
                    String next = conn.getHeaderField("Location");
                    if (next == null) throw new java.io.IOException("No redirect location");
                    url = url.resolve(next);
                    continue;
                }
                if (status != 200 || (conn.getContentLength() >= 0 && conn.getContentLength() != size)) {
                    throw new java.io.IOException("Invalid asset response");
                }
                MessageDigest hash = MessageDigest.getInstance("SHA-256");
                byte[] buffer = new byte[64 * 1024];
                long total = 0;
                try (InputStream input = conn.getInputStream(); FileOutputStream out = new FileOutputStream(destination)) {
                    int len;
                    while ((len = input.read(buffer)) != -1) {
                        total += len;
                        if (total > size || Thread.currentThread().isInterrupted()
                                || android.os.SystemClock.elapsedRealtime() > deadline) {
                            throw new java.io.IOException("Asset transfer interrupted or too large");
                        }
                        hash.update(buffer, 0, len);
                        out.write(buffer, 0, len);
                    }
                }
                byte[] expected = new byte[32];
                for (int j = 0; j < expected.length; j++) {
                    expected[j] = (byte) Integer.parseInt(expectedHash.substring(j * 2, j * 2 + 2), 16);
                }
                if (total != size || !MessageDigest.isEqual(hash.digest(), expected)) {
                    throw new SecurityException("Asset checksum");
                }
                return;
            } finally {
                conn.disconnect();
            }
        }
        throw new java.io.IOException("Too many redirects");
    }

    @SuppressWarnings("deprecation")
    private int infoFlags() {
        return Build.VERSION.SDK_INT >= 28
                ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
    }

    @SuppressWarnings("deprecation")
    private PackageInfo installed() throws PackageManager.NameNotFoundException {
        return activity.getPackageManager().getPackageInfo(activity.getPackageName(), infoFlags());
    }

    @SuppressWarnings("deprecation")
    private static Signature[] signers(PackageInfo info) {
        return Build.VERSION.SDK_INT >= 28
                ? (info.signingInfo == null ? null : info.signingInfo.getApkContentsSigners())
                : info.signatures;
    }

    @SuppressWarnings("deprecation")
    private static long code(PackageInfo info) {
        return Build.VERSION.SDK_INT >= 28 ? info.getLongVersionCode() : info.versionCode;
    }

    @SuppressWarnings("deprecation")
    private void checkIdentity(File file, String expectedVersion) throws Exception {
        PackageInfo current = installed();
        PackageInfo candidate = activity.getPackageManager().getPackageArchiveInfo(file.getAbsolutePath(), infoFlags());
        if (candidate == null || !current.packageName.equals(candidate.packageName)
                || !expectedVersion.equals(candidate.versionName) || code(candidate) <= code(current)) {
            throw new SecurityException("Wrong package or version");
        }
        Signature[] have = signers(current);
        Signature[] next = signers(candidate);
        if (have == null || next == null || have.length == 0 || have.length != next.length
                || !new HashSet<>(Arrays.asList(have)).equals(new HashSet<>(Arrays.asList(next)))) {
            throw new SecurityException("Wrong signing certificate");
        }
    }
}
