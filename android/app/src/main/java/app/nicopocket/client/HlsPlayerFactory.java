package app.nicopocket.client;

import android.content.Context;
import android.net.Uri;
import android.view.LayoutInflater;
import android.view.View;
import android.widget.FrameLayout;
import androidx.annotation.NonNull;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.Player;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.okhttp.OkHttpDataSource;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.hls.HlsMediaSource;
import androidx.media3.ui.PlayerView;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMessageCodec;
import io.flutter.plugin.platform.PlatformView;
import io.flutter.plugin.platform.PlatformViewFactory;
import java.io.IOException;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import okhttp3.OkHttpClient;

@UnstableApi
final class HlsPlayerFactory extends PlatformViewFactory {
    private static final String ASSET = "asset.domand.nicovideo.jp";
    private static final String HOST = "delivery.domand.nicovideo.jp";
    private final BinaryMessenger messenger;

    HlsPlayerFactory(BinaryMessenger messenger) {
        super(StandardMessageCodec.INSTANCE);
        this.messenger = messenger;
    }

    @Override @NonNull
    public PlatformView create(@NonNull Context context, int id, Object arguments) {
        return new HlsView(context, id, arguments instanceof Map ? (Map<?, ?>) arguments : java.util.Collections.emptyMap());
    }

    private final class HlsView implements PlatformView {
        final ExoPlayer player;
        final PlayerView view;
        final TimedComments comments;
        final MethodChannel channel;
        boolean invalid;

        HlsView(Context context, int id, Map<?, ?> args) {
            view = (PlayerView) LayoutInflater.from(context).inflate(R.layout.nico_player, null);
            player = new ExoPlayer.Builder(context).build();
            player.setAudioAttributes(AudioAttributes.DEFAULT, true);
            player.setHandleAudioBecomingNoisy(true);
            view.setPlayer(player);
            comments = new TimedComments(context, player);
            View surface = view.getVideoSurfaceView();
            FrameLayout overlay = surface != null && surface.getParent() instanceof FrameLayout
                    ? (FrameLayout) surface.getParent() : view.getOverlayFrameLayout();
            if (overlay != null) overlay.addView(comments, new FrameLayout.LayoutParams(-1, -1));
            player.addListener(new Player.Listener() {
                @Override public void onEvents(@NonNull Player player, @NonNull Player.Events events) {
                    view.setKeepScreenOn(player.isPlaying());
                    comments.invalidate();
                }
            });
            channel = new MethodChannel(messenger, "nicopocket/hls/" + id);
            channel.setMethodCallHandler(this::call);
            try {
                if (!(args.get("uri") instanceof String)) throw new IllegalArgumentException();
                Uri uri = Uri.parse((String) args.get("uri"));
                if (!"https".equals(uri.getScheme()) || !HOST.equals(uri.getHost())
                        || uri.getUserInfo() != null || (uri.getPort() != -1 && uri.getPort() != 443)) {
                    throw new IllegalArgumentException();
                }
                final String cookie = args.get("cookie") instanceof String ? (String) args.get("cookie") : "";
                if (!cookie.isEmpty() && !cookie.matches("domand_bid=[A-Za-z0-9._~%+=/-]{1,4096}")) {
                    throw new IllegalArgumentException();
                }
                var http = new OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
                    .connectTimeout(12, TimeUnit.SECONDS).readTimeout(20, TimeUnit.SECONDS)
                    .addInterceptor(chain -> {
                        var request = chain.request();
                        var url = request.url();
                        if (!url.isHttps() || url.port() != 443 || !(HOST.equals(url.host()) || ASSET.equals(url.host()))
                                || !url.username().isEmpty() || !url.password().isEmpty()) {
                            throw new IOException("Unexpected HLS origin");
                        }
                        var builder = request.newBuilder();
                        if (!cookie.isEmpty() && HOST.equals(url.host())) builder.header("Cookie", cookie);
                        return chain.proceed(builder.build());
                    }).build();
                var data = new OkHttpDataSource.Factory(http).setUserAgent("NicoPocket Android");
                var item = new MediaItem.Builder().setUri(uri).setMimeType(MimeTypes.APPLICATION_M3U8).build();
                player.setMediaSource(new HlsMediaSource.Factory(data).createMediaSource(item));
                player.prepare();
            } catch (RuntimeException e) {
                invalid = true;
            }
        }

        private void call(MethodCall call, MethodChannel.Result r) {
            switch (call.method) {
                case "status":
                    var status = new HashMap<String, Object>();
                    long length = player.getDuration();
                    status.put("duration", length == C.TIME_UNSET ? 0L : length);
                    status.put("position", player.getCurrentPosition());
                    status.put("playing", player.getPlayWhenReady() && player.getPlaybackState() != Player.STATE_ENDED);
                    status.put("buffering", player.getPlaybackState() == Player.STATE_BUFFERING);
                    status.put("ended", player.getPlaybackState() == Player.STATE_ENDED);
                    status.put("ready", player.getPlaybackState() == Player.STATE_READY);
                    status.put("failed", invalid || player.getPlayerError() != null);
                    r.success(status);
                    break;
                case "toggle":
                    if (player.getPlayWhenReady() && player.getPlaybackState() != Player.STATE_ENDED) {
                        player.pause();
                    } else {
                        if (player.getPlaybackState() == Player.STATE_ENDED) player.seekTo(0);
                        player.play();
                    }
                    r.success(null);
                    break;
                case "pause":
                    player.pause();
                    r.success(null);
                    break;
                case "seek":
                    if (call.arguments instanceof Number && player.isCurrentMediaItemSeekable()) {
                        long p = Math.max(0, ((Number) call.arguments).longValue());
                        if (player.getDuration() > 0) player.seekTo(Math.min(player.getDuration(), p));
                        comments.invalidate();
                    }
                    r.success(null);
                    break;
                case "speed":
                    if (call.arguments instanceof Number) {
                        float speed = ((Number) call.arguments).floatValue();
                        if (speed >= .5f && speed <= 2f) player.setPlaybackSpeed(speed);
                    }
                    r.success(null);
                    break;
                case "comments":
                    comments.replace(call.arguments);
                    r.success(null);
                    break;
                case "showComments":
                    comments.setVisibility(Boolean.FALSE.equals(call.arguments) ? View.INVISIBLE : View.VISIBLE);
                    comments.invalidate();
                    r.success(null);
                    break;
                default:
                    r.notImplemented();
            }
        }

        @Override public View getView() { return view; }

        @Override public void dispose() {
            channel.setMethodCallHandler(null);
            view.setKeepScreenOn(false);
            view.setPlayer(null);
            player.release();
        }
    }
}
