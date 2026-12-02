package app.nicopocket.client;

import android.content.Intent;
import androidx.annotation.NonNull;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public final class MainActivity extends FlutterActivity {
    private MethodChannel channel, updateChannel;
    private AppUpdater updater;
    private boolean listening;
    private String pending;

    private static String sharedText(Intent intent) {
        if (intent == null || !Intent.ACTION_SEND.equals(intent.getAction())
                || !"text/plain".equals(intent.getType())) return null;
        CharSequence text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT);
        return text == null ? null : text.subSequence(0, Math.min(text.length(), 8192)).toString();
    }

    @Override
    @androidx.annotation.OptIn(markerClass = androidx.media3.common.util.UnstableApi.class)
    public void configureFlutterEngine(@NonNull FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        engine.getPlatformViewsController().getRegistry().registerViewFactory(
                "nicopocket/hls", new HlsPlayerFactory(engine.getDartExecutor().getBinaryMessenger()));
        updater = new AppUpdater(this);
        updateChannel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "nicopocket/update");
        updateChannel.setMethodCallHandler(updater::handle);
        pending = sharedText(getIntent());
        channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "nicopocket/links");
        channel.setMethodCallHandler((call, result) -> {
            if ("takeInitial".equals(call.method)) {
                listening = true;
                String value = pending;
                pending = null;
                result.success(value);
            } else {
                result.notImplemented();
            }
        });
    }

    @Override
    public void onNewIntent(@NonNull Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        String value = sharedText(intent);
        if (value == null) return;
        if (listening && channel != null) {
            channel.invokeMethod("open", value);
        } else {
            pending = value;
        }
    }

    @Override
    public void cleanUpFlutterEngine(@NonNull FlutterEngine engine) {
        if (updateChannel != null) updateChannel.setMethodCallHandler(null);
        updateChannel = null;
        if (updater != null) updater.close();
        updater = null;
        if (channel != null) channel.setMethodCallHandler(null);
        channel = null;
        listening = false;
        super.cleanUpFlutterEngine(engine);
    }
}
