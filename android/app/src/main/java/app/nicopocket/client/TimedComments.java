package app.nicopocket.client;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.view.View;
import androidx.media3.common.Player;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;

final class TimedComments extends View {
    private static final long FLOW_MS = 4200, FIXED_MS = 2800;
    private static final int LANES = 8;
    private final Player player;
    private final Paint brush = new Paint(Paint.ANTI_ALIAS_FLAG);
    private List<Comment> input = new ArrayList<>();
    private List<DrawComment> layout = new ArrayList<>();

    private record Comment(long ms, String text, int kind, int font, int color) {}
    private record DrawComment(Comment comment, int lane, float size, float width) {}

    TimedComments(Context context, Player player) {
        super(context);
        this.player = player;
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        brush.setTypeface(Typeface.create("sans-serif", Typeface.BOLD));
        brush.setStrokeJoin(Paint.Join.ROUND);
    }

    void replace(Object args) {
        input.clear();
        if (args instanceof List) for (Object value : (List<?>) args) {
            if (!(value instanceof Map) || input.size() >= 5000) continue;
            Map<?, ?> m = (Map<?, ?>) value;
            if (!(m.get("body") instanceof String) || !(m.get("ms") instanceof Number)) continue;
            input.add(new Comment(((Number) m.get("ms")).longValue(), (String) m.get("body"),
                    num(m.get("place"), 0), num(m.get("font"), 1), num(m.get("color"), 0xffffff)));
        }
        input.sort(Comparator.comparingLong(Comment::ms));
        relayout();
    }

    private static int num(Object n, int fallback) {
        return n instanceof Number ? ((Number) n).intValue() : fallback;
    }

    @Override protected void onSizeChanged(int w, int h, int oldW, int oldH) {
        super.onSizeChanged(w, h, oldW, oldH);
        relayout();
    }

    private void relayout() {
        layout.clear();
        float w = getWidth(), h = getHeight();
        if (w <= 0 || h <= 0) { invalidate(); return; }
        float base = h * .049f;
        long[][] free = {new long[LANES], new long[2], new long[2]};
        for (Comment c : input) {
            int kind = Math.max(0, Math.min(2, c.kind()));
            float size = base * (c.font() == 2 ? 1.42f : c.font() == 0 ? .8f : 1f);
            brush.setTextSize(size);
            float width = brush.measureText(c.text());
            if (width > w * .8f) {
                size *= w * .8f / width;
                brush.setTextSize(size);
                width = brush.measureText(c.text());
            }
            for (int lane = 0; lane < free[kind].length; lane++) {
                if (free[kind][lane] > c.ms()) continue;
                // Worst case: next comment crosses the screen faster (longer text).
                long gap = kind == 0
                    ? (long) (FLOW_MS * Math.max(width / (w + width), .8f / 1.8f)) + 55
                    : FIXED_MS;
                free[kind][lane] = c.ms() + gap;
                layout.add(new DrawComment(c, lane, size, width));
                break;
            }
        }
        invalidate();
    }

    @Override protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        final long now = player.getCurrentPosition();
        final float w = getWidth(), h = getHeight();
        int lo = 0, hi = layout.size();
        while (lo < hi) {
            int mid = (lo + hi) >>> 1;
            if (layout.get(mid).comment().ms() < now - FLOW_MS) lo = mid + 1;
            else hi = mid;
        }
        for (int i = lo; i < layout.size(); i++) {
            DrawComment row = layout.get(i);
            Comment c = row.comment();
            long age = now - c.ms();
            if (age < 0) break;
            boolean flow = c.kind() == 0;
            if (age >= (flow ? FLOW_MS : FIXED_MS)) continue;
            float x = flow ? w - (w + row.width()) * age / FLOW_MS : (w - row.width()) / 2f;
            float y = flow ? h * (.235f + .072f * row.lane())
                    : (c.kind() == 1 ? h * (.085f + .075f * row.lane())
                                      : h * (.93f - .075f * row.lane()));
            brush.setTextSize(row.size());
            brush.setStrokeWidth(Math.max(1.5f, row.size() * .123f));
            brush.setStyle(Paint.Style.STROKE);
            brush.setColor(c.color() == 0x202024 ? 0xfff3f3f3 : Color.BLACK);
            canvas.drawText(c.text(), x, y, brush);
            brush.setStyle(Paint.Style.FILL);
            brush.setColor(0xff000000 | c.color());
            canvas.drawText(c.text(), x, y, brush);
        }
        if (player.isPlaying()) postInvalidateOnAnimation();
    }
}
