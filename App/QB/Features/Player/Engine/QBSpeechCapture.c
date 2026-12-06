// قراءة صوت البث نفسه لمزامنة الترجمة على الصوت (زر "مزامنة تلقائية").
//
// المشغّل اللي يعرض الفيلم ما يعطي صوته للتطبيق، فنفتح نفس الرابط بنسخة VLC ثانية صامتة بدون صورة
// (libvlc من MobileVLCKit نفسه)، من مكان معيّن ولمدة معيّنة، ونستلم الصوت أحادي 8000 هرتز
// عن طريق libvlc_audio_set_callbacks (ما يطلع منه أي صوت للسماعة). يشتغل مع MKV وMP4 وTS وHLS،
// يعني مع المشغّلين الاثنين (VLC والمشغّل الأصلي) لأنه ما يلمس المشغّل الشغّال.
//
// بداية الصوت بوقت الفيلم: وقت المشغّل + (موعد أول عينة - الساعة)، تنحسب كل عُشر ثانية بحلقة الانتظار
// (مو داخل خيط الصوت)، والسويفت ياخذ الوسيط (يتجاهل القفزات).

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define QB_SPEECH_STARTS 4096

typedef struct libvlc_instance_t libvlc_instance_t;
typedef struct libvlc_media_t libvlc_media_t;
typedef struct libvlc_media_player_t libvlc_media_player_t;

extern libvlc_instance_t *libvlc_new(int argc, const char *const *argv);
extern void libvlc_release(libvlc_instance_t *p_instance);
extern libvlc_media_t *libvlc_media_new_location(libvlc_instance_t *p_instance, const char *psz_mrl);
extern libvlc_media_t *libvlc_media_new_path(libvlc_instance_t *p_instance, const char *path);
extern void libvlc_media_add_option(libvlc_media_t *p_md, const char *psz_options);
extern void libvlc_media_release(libvlc_media_t *p_md);
extern libvlc_media_player_t *libvlc_media_player_new_from_media(libvlc_media_t *p_md);
extern void libvlc_media_player_release(libvlc_media_player_t *p_mi);
extern int libvlc_media_player_play(libvlc_media_player_t *p_mi);
extern void libvlc_media_player_stop(libvlc_media_player_t *p_mi);
extern int64_t libvlc_media_player_get_time(libvlc_media_player_t *p_mi);
extern int libvlc_media_player_get_state(libvlc_media_player_t *p_mi);
extern int64_t libvlc_clock(void);

typedef void (*qb_play_cb)(void *data, const void *samples, unsigned count, int64_t pts);
typedef void (*qb_pause_cb)(void *data, int64_t pts);
typedef void (*qb_drain_cb)(void *data);
extern void libvlc_audio_set_callbacks(libvlc_media_player_t *mp, qb_play_cb play, qb_pause_cb pause,
                                       qb_pause_cb resume, qb_pause_cb flush, qb_drain_cb drain, void *opaque);
extern void libvlc_audio_set_format(libvlc_media_player_t *mp, const char *format, unsigned rate, unsigned channels);

static void qb_state_set_progress(int64_t *state, double progress) {
    uint64_t bits = 0;
    memcpy(&bits, &progress, sizeof(bits));
    __atomic_store_n((uint64_t *)&state[0], bits, __ATOMIC_RELEASE);
}

double qb_speech_capture_progress(const int64_t *state) {
    if (!state) return 0.0;
    uint64_t bits = __atomic_load_n((const uint64_t *)&state[0], __ATOMIC_ACQUIRE);
    double progress = 0.0;
    memcpy(&progress, &bits, sizeof(progress));
    return progress;
}

void qb_speech_capture_cancel(int64_t *state) {
    if (state) __atomic_store_n(&state[1], 1, __ATOMIC_RELEASE);
}

int32_t qb_speech_capture_is_cancelled(const int64_t *state) {
    return state && __atomic_load_n(&state[1], __ATOMIC_ACQUIRE) != 0;
}

int32_t qb_speech_capture_estimates_count(const int64_t *state) {
    if (!state) return 0;
    int64_t count = __atomic_load_n(&state[2], __ATOMIC_ACQUIRE);
    return count > INT32_MAX ? INT32_MAX : (int32_t)count;
}

typedef struct {
    libvlc_media_player_t *mp;
    float *out;
    int capacity;
    int written;
    double *starts;
    int startsCapacity;
    int startsCount;
    int rate;
    int stopping;
    int hasFirst;
    int64_t firstPts;
} qb_speech_cap_ctx;

static void qb_speech_cap_play(void *data, const void *samples, unsigned count, int64_t pts) {
    qb_speech_cap_ctx *c = (qb_speech_cap_ctx *)data;
    if (!c || count == 0 || __atomic_load_n(&c->stopping, __ATOMIC_ACQUIRE)) return;
    int before = __atomic_load_n(&c->written, __ATOMIC_ACQUIRE);
    // ما نسأل المشغّل عن شي هنا (خيط الصوت): نحفظ موعد أول عينة بس، والتقدير يصير بالحلقة الثانية
    if (!__atomic_load_n(&c->hasFirst, __ATOMIC_ACQUIRE)) {
        c->firstPts = pts;
        __atomic_store_n(&c->hasFirst, 1, __ATOMIC_RELEASE);
    }
    const int16_t *s = (const int16_t *)samples;
    int room = c->capacity - before;
    int n = (int)count < room ? (int)count : room;
    for (int i = 0; i < n; i++) c->out[before + i] = (float)s[i] / 32768.0f;
    __atomic_store_n(&c->written, before + (n > 0 ? n : 0), __ATOMIC_RELEASE);
}

/// يرجّع عدد العينات اللي انقرت (أحادي، rate هرتز)، أو سالب لو ما انفتح المصدر أو أُلغي.
/// optionsJoined: خيارات إضافية للرابط مفصولة بسطر جديد (مثل :http-user-agent=...).
/// starts: مكان لـ QB_SPEECH_STARTS تقدير لبداية الصوت بوقت الفيلم (بالثواني).
/// state: [0] تمثيل ذري للتقدّم، [1] علم إلغاء ذري، [2] عدد التقديرات.
int qb_speech_capture(const char *url, const char *optionsJoined, int isFile, int rate,
                     float *out, int capacity, double *starts, int64_t *state,
                     double startSec, double seconds, double timeoutSec) {
    if (!url || !out || capacity <= 0 || rate <= 0) return -1;
    const char *args[] = { "--no-video", "--no-spu", "--no-osd", "--no-stats", "--quiet", "--no-sub-autodetect-file" };
    libvlc_instance_t *vlc = libvlc_new(6, args);
    if (!vlc) return -2;
    libvlc_media_t *m = isFile ? libvlc_media_new_path(vlc, url) : libvlc_media_new_location(vlc, url);
    if (!m) { libvlc_release(vlc); return -3; }
    if (optionsJoined && optionsJoined[0]) {
        char *copy = strdup(optionsJoined);
        if (copy) {
            char *save = NULL;
            for (char *line = strtok_r(copy, "\n", &save); line; line = strtok_r(NULL, "\n", &save)) {
                if (line[0]) libvlc_media_add_option(m, line);
            }
            free(copy);
        }
    }
    char opt[64];
    snprintf(opt, sizeof opt, ":start-time=%.2f", startSec);
    libvlc_media_add_option(m, opt);
    snprintf(opt, sizeof opt, ":stop-time=%.2f", startSec + seconds + 1.0);
    libvlc_media_add_option(m, opt);
    libvlc_media_add_option(m, ":no-video");
    libvlc_media_add_option(m, ":no-spu");
    libvlc_media_add_option(m, ":network-caching=1000");
    libvlc_media_add_option(m, ":http-reconnect");
    libvlc_media_player_t *mp = libvlc_media_player_new_from_media(m);
    libvlc_media_release(m);
    if (!mp) { libvlc_release(vlc); return -4; }

    qb_speech_cap_ctx c;
    memset(&c, 0, sizeof c);
    c.mp = mp;
    c.out = out;
    c.capacity = capacity;
    c.starts = starts;
    c.startsCapacity = starts ? QB_SPEECH_STARTS : 0;
    c.rate = rate;
    libvlc_audio_set_callbacks(mp, qb_speech_cap_play, NULL, NULL, NULL, NULL, &c);
    libvlc_audio_set_format(mp, "S16N", (unsigned)rate, 1);

    int result = -5;
    if (libvlc_media_player_play(mp) == 0) {
        int want = (int)(seconds * rate);
        if (want > capacity) want = capacity;
        double waited = 0;
        while (waited < timeoutSec) {
            if (qb_speech_capture_is_cancelled(state)) { result = -6; break; }
            int w = __atomic_load_n(&c.written, __ATOMIC_ACQUIRE);
            qb_state_set_progress(state, want > 0 ? (double)w / (double)want : 0.0);
            if (w >= want) break;
            // بداية الصوت بوقت الفيلم: وقت المشغّل الحين + (موعد أول عينة - الساعة الحين)
            if (__atomic_load_n(&c.hasFirst, __ATOMIC_ACQUIRE) && starts) {
                int startsCount = __atomic_load_n(&c.startsCount, __ATOMIC_ACQUIRE);
                if (startsCount < c.startsCapacity) {
                    int64_t firstPts = __atomic_load_n(&c.firstPts, __ATOMIC_ACQUIRE);
                    int64_t now = libvlc_clock();
                    int64_t t = libvlc_media_player_get_time(mp);
                    if (t >= 0) {
                        c.starts[startsCount] = (double)t / 1000.0 + (double)(firstPts - now) / 1000000.0;
                        __atomic_store_n(&c.startsCount, startsCount + 1, __ATOMIC_RELEASE);
                    }
                }
            }
            int st = libvlc_media_player_get_state(mp);
            // 5 = Stopped، 6 = Ended، 7 = Error
            if (st >= 5) break;
            usleep(100000);
            waited += 0.1;
        }
        if (result != -6) result = __atomic_load_n(&c.written, __ATOMIC_ACQUIRE);
    }
    // ما نسأل المشغّل عن الوقت وهو يتسكّر (قفل واحد): نوقف الدفعات أول وننتظر اللي بالطريق
    __atomic_store_n(&c.stopping, 1, __ATOMIC_RELEASE);
    usleep(250000);
    libvlc_media_player_stop(mp);
    libvlc_media_player_release(mp);
    libvlc_release(vlc);
    if (state) {
        int count = __atomic_load_n(&c.startsCount, __ATOMIC_ACQUIRE);
        __atomic_store_n(&state[2], count, __ATOMIC_RELEASE);
        qb_state_set_progress(state, 1.0);
    }
    return result;
}
