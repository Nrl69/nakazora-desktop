// starview-save: writes the edited copy of a video for Nakazora View. A program of its own, so an ffmpeg update that breaks
// its link never keeps the viewer from opening, and a save can be stopped at any moment.
//
//   starview-save --probe FILE               what the file is, and for every frame its time and whether it can start a copy
//   starview-save --strip FILE COUNT HEIGHT [FROM TO]...
//                                            COUNT small pictures, spread over the whole length or over these parts of it
//   starview-save IN OUT [--keep FROM TO]... [--turn N] [--mirror] [--crop X Y W H] [--size W H] [--fps N D]
//                        [--mute] [--snap]
//
// Everything that can be copied is copied: sound always, and the picture whenever only parts are left out. For that,
// H.264 can start anew at any frame: the frames between a cut and the next key frame are encoded again and carry a
// parameter set number of their own, so both kinds live in one stream. Cropping, a new size or a new frame rate, and
// exact cuts in other formats, encode the whole picture again, in the same format and with the same time stamps.
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavfilter/avfilter.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>
#include <libavformat/avformat.h>
#include <libavutil/display.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>
}
#include <algorithm>
#include <climits>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <string>
#include <sys/resource.h>
#include <vector>

namespace {
struct Fail : std::runtime_error {
    using runtime_error::runtime_error;
};
int check(int r, const char *what)
{
    if (r < 0) {
        char e[AV_ERROR_MAX_STRING_SIZE];
        av_strerror(r, e, sizeof e);
        throw Fail(std::string(what) + ": " + e);
    }
    return r;
}

struct PacketFree { void operator()(AVPacket *p) const { av_packet_free(&p); } };
struct FrameFree { void operator()(AVFrame *f) const { av_frame_free(&f); } };
struct CodecFree { void operator()(AVCodecContext *c) const { avcodec_free_context(&c); } };
struct GraphFree { void operator()(AVFilterGraph *g) const { avfilter_graph_free(&g); } };
struct ScaleFree { void operator()(SwsContext *c) const { sws_freeContext(c); } };
struct InFree { void operator()(AVFormatContext *c) const { avformat_close_input(&c); } };
struct OutFree {
    void operator()(AVFormatContext *c) const
    {
        if (c->pb)
            avio_closep(&c->pb);
        avformat_free_context(c);
    }
};
using Packet = std::unique_ptr<AVPacket, PacketFree>;
using Frame = std::unique_ptr<AVFrame, FrameFree>;
using Codec = std::unique_ptr<AVCodecContext, CodecFree>;
using Graph = std::unique_ptr<AVFilterGraph, GraphFree>;
using In = std::unique_ptr<AVFormatContext, InFree>;
using Out = std::unique_ptr<AVFormatContext, OutFree>;
using Bytes = std::vector<uint8_t>;

Packet newPacket() { return Packet(av_packet_alloc()); }

In openInput(const std::string &path)
{
    AVFormatContext *c = nullptr;
    // "file:" keeps a name with a colon in it from being taken for an address
    check(avformat_open_input(&c, ("file:" + path).c_str(), nullptr, nullptr), "The file couldn't be opened");
    In in(c);
    check(avformat_find_stream_info(c, nullptr), "The file couldn't be read");
    return in;
}

std::string endingOf(const std::string &path)
{
    const size_t slash = path.rfind('/'), dot = path.rfind('.');
    if (dot == std::string::npos || (slash != std::string::npos && dot < slash))
        return {};
    std::string e = path.substr(dot + 1);
    std::transform(e.begin(), e.end(), e.begin(), [](unsigned char c) { return std::tolower(c); });
    return e;
}

// ------------------------------------------------------------------ H.264 parameter sets

struct Bits {
    Bytes d;
    size_t at = 0;
    Bits(const uint8_t *p, size_t n)
    {
        for (size_t i = 0; i < n; ++i)
            if (!(i >= 2 && p[i] == 3 && !p[i - 1] && !p[i - 2])) // the filler byte after two zeros
                d.push_back(p[i]);
    }
    unsigned bit()
    {
        if (at >= d.size() * 8)
            throw Fail("The video's header is damaged");
        const unsigned b = d[at / 8] >> (7 - at % 8) & 1;
        ++at;
        return b;
    }
    unsigned number() // Exp-Golomb
    {
        int zeros = 0;
        while (!bit())
            if (++zeros > 31)
                throw Fail("The video's header is damaged");
        unsigned v = 1;
        while (zeros--)
            v = v << 1 | bit();
        return v - 1;
    }
};

// the header MP4 and Matroska keep for an H.264 stream
struct Avcc {
    Bytes head; // version, profile, level
    int lengthSize = 0;
    std::vector<Bytes> sps, pps;
    Bytes rest;

    static bool is(const AVCodecParameters *p) { return p->codec_id == AV_CODEC_ID_H264 && p->extradata_size >= 7 && p->extradata[0] == 1; }
    static Avcc read(const uint8_t *d, int n)
    {
        Avcc a;
        a.head.assign(d, d + 4);
        a.lengthSize = (d[4] & 3) + 1;
        int at = 5;
        auto list = [&](std::vector<Bytes> &to, int mask) {
            if (at >= n)
                throw Fail("The video's header is damaged");
            for (int count = d[at++] & mask; count > 0; --count) {
                const int len = at + 2 <= n ? d[at] << 8 | d[at + 1] : n;
                at += 2;
                if (len < 2 || at + len > n)
                    throw Fail("The video's header is damaged");
                to.emplace_back(d + at, d + at + len);
                at += len;
            }
        };
        list(a.sps, 31);
        list(a.pps, 255);
        a.rest.assign(d + at, d + n);
        return a;
    }
    Bytes write() const
    {
        Bytes o = head;
        o.push_back(uint8_t(0xfc | (lengthSize - 1)));
        auto list = [&](const std::vector<Bytes> &l) {
            for (const Bytes &b : l) {
                o.push_back(uint8_t(b.size() >> 8));
                o.push_back(uint8_t(b.size() & 255));
                o.insert(o.end(), b.begin(), b.end());
            }
        };
        o.push_back(uint8_t(0xe0 | sps.size()));
        list(sps);
        o.push_back(uint8_t(pps.size()));
        list(pps);
        o.insert(o.end(), rest.begin(), rest.end());
        return o;
    }
    // a number none of the source's sets has
    int freeNumber() const
    {
        std::set<unsigned> used;
        for (const Bytes &s : sps)
            used.insert(Bits(s.data() + std::min<size_t>(4, s.size()), s.size() - std::min<size_t>(4, s.size())).number());
        for (const Bytes &s : pps)
            used.insert(Bits(s.data() + 1, s.size() - 1).number());
        int n = 0;
        while (used.count(unsigned(n)))
            ++n;
        return n < 32 && sps.size() < 31 && pps.size() < 255 ? n : -1;
    }
};

// the units of a stream with start codes
std::vector<Bytes> unitsOf(const uint8_t *d, size_t n)
{
    std::vector<Bytes> out;
    size_t start = SIZE_MAX;
    auto end = [&](size_t e) {
        if (start == SIZE_MAX)
            return;
        while (e > start && !d[e - 1])
            --e;
        if (e > start)
            out.emplace_back(d + start, d + e);
    };
    for (size_t i = 0; i + 3 <= n;) {
        if (!d[i] && !d[i + 1] && d[i + 2] == 1) {
            end(i);
            start = i += 3;
        } else {
            ++i;
        }
    }
    end(n);
    return out;
}

// whether a packet (units with their length in front) is one a decoder can start at with nothing before it
bool isIdr(const AVPacket *p, int lengthSize)
{
    for (int at = 0; at + lengthSize < p->size;) {
        uint32_t len = 0;
        for (int i = 0; i < lengthSize; ++i)
            len = len << 8 | p->data[at + i];
        at += lengthSize;
        if ((p->data[at] & 31) == 5)
            return true;
        if (len > uint32_t(p->size - at))
            break;
        at += int(len);
    }
    return false;
}

// ------------------------------------------------------------------ how a picture is turned

// first `turn` quarter turns clockwise, then mirrored left to right
struct Orient {
    int turn = 0;
    bool mirror = false;
    bool none() const { return !turn && !mirror; }
    // this one after `first`
    Orient after(const Orient &first) const
    {
        return {((first.mirror ? 4 - turn : turn) + first.turn) % 4, mirror != first.mirror};
    }
    static Orient of(const AVCodecParameters *p)
    {
        const AVPacketSideData *s = av_packet_side_data_get(p->coded_side_data, p->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX);
        if (!s || s->size < 9 * sizeof(int32_t))
            return {};
        int32_t m[9];
        memcpy(m, s->data, sizeof m);
        const bool mirror = double(m[0]) * m[4] - double(m[1]) * m[3] < 0;
        if (mirror) // seen mirrored, what is left is a plain turn
            av_display_matrix_flip(m, 1, 0);
        const double angle = av_display_rotation_get(m); // counter-clockwise
        if (std::isnan(angle))
            return {};
        return {((int(std::lround(-angle / 90)) % 4) + 4) % 4, mirror};
    }
    void put(AVCodecParameters *p) const
    {
        av_packet_side_data_remove(p->coded_side_data, &p->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX);
        if (none())
            return;
        int32_t m[9];
        av_display_rotation_set(m, 90.0 * turn); // clockwise, unlike what av_display_rotation_get answers
        if (mirror)
            av_display_matrix_flip(m, 1, 0);
        AVPacketSideData *s = av_packet_side_data_new(&p->coded_side_data, &p->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX, sizeof m, 0);
        if (!s)
            throw Fail("Out of memory");
        memcpy(s->data, m, sizeof m);
    }
    std::string filters() const
    {
        std::string f = turn == 1 ? "transpose=clock," : turn == 2 ? "hflip,vflip," : turn == 3 ? "transpose=cclock," : "";
        return mirror ? f + "hflip," : f;
    }
};

// ------------------------------------------------------------------ the job

struct Wish {
    std::vector<std::pair<double, double>> keep; // seconds; empty: all of it
    Orient orient;
    int crop[4] = {0, 0, 0, 0}; // x, y, width, height in the picture as it is shown (after turning); width 0: all
    int size[2] = {0, 0};
    AVRational fps{0, 1};
    bool mute = false;
    bool snap = false; // cuts move to the nearest key frame, so that nothing is encoded
};

struct Entry {
    int64_t pts, dur;
    bool key;
    bool idr;   // H.264: a new parameter set may start here
    bool clean; // a key frame nothing after it is shown before
};
struct Piece {        // of the new video, in the order of decoding
    bool copy;
    size_t from, to;  // copied: these packets of the source
    int64_t a, b;     // encoded: the frames with a <= time < b
    std::vector<Packet> made;
};
struct Range {
    int64_t a, b;           // the frames with a <= time < b, in the video's own time unit
    int64_t base, out;      // the moment `base` of the source is the moment `out` of the new video
    double from, to, start; // base, b and out in seconds
    std::vector<Piece> pieces;
};

class Source
{
public:
    std::string path;
    In in;
    int video = -1;
    AVStream *vs = nullptr;
    double zero = 0; // the time the file starts at
    std::vector<Entry> list;    // in the order of decoding
    std::vector<int64_t> shown; // every frame's time, in order
    Avcc avcc;
    int freeNumber = -1;

    explicit Source(const std::string &p) : path(p), in(openInput(p))
    {
        video = av_find_best_stream(in.get(), AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
        if (video < 0 || in->streams[video]->disposition & AV_DISPOSITION_ATTACHED_PIC)
            throw Fail("There is no video in this file");
        vs = in->streams[video];
        zero = in->start_time == AV_NOPTS_VALUE ? 0 : in->start_time / double(AV_TIME_BASE);
    }
    double seconds(int64_t ts) const { return ts * av_q2d(vs->time_base) - zero; }
    // a pass over the whole file: when every frame is shown, and where a copy may start
    void readFrames()
    {
        const AVCodecParameters *cp = vs->codecpar;
        if (Avcc::is(cp)) {
            avcc = Avcc::read(cp->extradata, cp->extradata_size);
            freeNumber = avcc.freeNumber();
        }
        In src = only({video});
        Packet pkt = newPacket();
        bool noTimes = false;
        while (av_read_frame(src.get(), pkt.get()) >= 0) {
            if (pkt->stream_index == video && !(pkt->flags & AV_PKT_FLAG_DISCARD)) {
                const int64_t t = pkt->pts != AV_NOPTS_VALUE ? pkt->pts : pkt->dts;
                noTimes |= pkt->pts == AV_NOPTS_VALUE;
                if (t == AV_NOPTS_VALUE)
                    throw Fail("This video has no time stamps");
                const bool key = pkt->flags & AV_PKT_FLAG_KEY;
                list.push_back({t, pkt->duration, key, key && avcc.lengthSize && isIdr(pkt.get(), avcc.lengthSize), false});
            }
            av_packet_unref(pkt.get());
        }
        if (list.empty())
            throw Fail("There is no video in this file");
        int64_t least = INT64_MAX;
        for (size_t i = list.size(); i--;) {
            list[i].clean = list[i].key && list[i].pts <= least;
            least = std::min(least, list[i].pts);
        }
        for (const Entry &e : list)
            shown.push_back(e.pts);
        std::sort(shown.begin(), shown.end());
        // two frames at one moment, or packets without a time of their own, can't be told apart by it
        m_sure = !noTimes && std::adjacent_find(shown.begin(), shown.end()) == shown.end();
    }
    bool canCopy() const { return m_sure; }
    bool canSplice() const
    {
        const AVCodecParameters *cp = vs->codecpar;
        return m_sure && freeNumber >= 0 && (cp->field_order == AV_FIELD_PROGRESSIVE || cp->field_order == AV_FIELD_UNKNOWN)
            && avcodec_find_encoder_by_name("libx264");
    }
    // the file opened again, reading only these streams
    In only(const std::set<int> &streams) const
    {
        In src = openInput(path);
        for (unsigned i = 0; i < src->nb_streams; ++i)
            src->streams[i]->discard = streams.count(int(i)) ? AVDISCARD_DEFAULT : AVDISCARD_ALL;
        return src;
    }
    // reads on to packet `index`, which is a key frame; the packet is left in `pkt`
    void find(In &src, size_t index, AVPacket *pkt) const
    {
        const int64_t want = list[index].pts;
        for (const bool jump : {true, false}) {
            if (jump && av_seek_frame(src.get(), video, want, AVSEEK_FLAG_BACKWARD) < 0)
                continue;
            if (!jump)
                src = only({video}); // from the start: some files can't be jumped in, or land behind the place
            while (av_read_frame(src.get(), pkt) >= 0) {
                if (pkt->stream_index == video) {
                    const int64_t t = pkt->pts != AV_NOPTS_VALUE ? pkt->pts : pkt->dts;
                    if (t == want)
                        return;
                    if (jump && t > want && pkt->flags & AV_PKT_FLAG_KEY)
                        break;
                }
                av_packet_unref(pkt);
            }
            av_packet_unref(pkt);
        }
        throw Fail("The file changed while it was being read");
    }

private:
    bool m_sure = false;
};

// Decodes the frames from one moment up to another, each with its own time.
void decode(const Source &s, int64_t a, int64_t b, int threads, const std::function<void(AVFrame *)> &take)
{
    size_t from = 0;
    for (size_t i = 0; i < s.list.size(); ++i)
        if (s.list[i].clean && s.list[i].pts <= a)
            from = i;
    const AVCodec *codec = avcodec_find_decoder(s.vs->codecpar->codec_id);
    if (!codec)
        throw Fail("This kind of video can't be read here");
    Codec dec(avcodec_alloc_context3(codec));
    check(avcodec_parameters_to_context(dec.get(), s.vs->codecpar), "The video can't be read");
    dec->pkt_timebase = s.vs->time_base;
    dec->thread_count = threads;
    check(avcodec_open2(dec.get(), nullptr, nullptr), "The video can't be read");
    Packet pkt = newPacket();
    Frame f(av_frame_alloc());
    bool done = false;
    auto drain = [&] {
        while (!done) {
            const int r = avcodec_receive_frame(dec.get(), f.get());
            if (r == AVERROR(EAGAIN) || r == AVERROR_EOF)
                return;
            check(r, "A frame couldn't be read");
            f->pts = f->best_effort_timestamp;
            if (f->pts >= b)
                done = true;
            else if (f->pts >= a)
                take(f.get());
        }
    };
    In src = s.only({s.video});
    s.find(src, from, pkt.get());
    do {
        if (pkt->stream_index == s.video) {
            const int r = avcodec_send_packet(dec.get(), pkt.get());
            if (r != AVERROR_INVALIDDATA) // a damaged packet is left out, as a player does
                check(r, "The video can't be read");
            drain();
        }
        av_packet_unref(pkt.get());
    } while (!done && av_read_frame(src.get(), pkt.get()) >= 0);
    if (!done) {
        avcodec_send_packet(dec.get(), nullptr);
        drain();
    }
}

void drainEncoder(AVCodecContext *enc, const std::function<void(AVPacket *)> &take)
{
    Packet p = newPacket();
    while (true) {
        const int r = avcodec_receive_packet(enc, p.get());
        if (r == AVERROR(EAGAIN) || r == AVERROR_EOF)
            return;
        check(r, "The video couldn't be encoded");
        take(p.get());
        av_packet_unref(p.get());
    }
}

void likeFrame(AVCodecContext *enc, const AVFrame *f)
{
    enc->width = f->width;
    enc->height = f->height;
    enc->pix_fmt = AVPixelFormat(f->format);
    enc->sample_aspect_ratio = f->sample_aspect_ratio;
    enc->color_range = f->color_range;
    enc->color_primaries = f->color_primaries;
    enc->color_trc = f->color_trc;
    enc->colorspace = f->colorspace;
    enc->chroma_sample_location = f->chroma_location;
}

// the encoder that keeps the source's format; "" when there is none (then it becomes H.264)
const char *encoderFor(AVCodecID id)
{
    const char *name = id == AV_CODEC_ID_HEVC ? "libx265" : id == AV_CODEC_ID_AV1 ? "libsvtav1" : id == AV_CODEC_ID_VP9 ? "libvpx-vp9" : id == AV_CODEC_ID_VP8 ? "libvpx" : "libx264";
    return avcodec_find_encoder_by_name(name) ? name : "libx264";
}

// the ending of a file the source's streams can be written to again
std::string endingFor(const Source &s, bool encode)
{
    const std::string own = endingOf(s.path);
    if (own == "mp4" || own == "m4v" || own == "mov" || own == "mkv" || (own == "webm" && (!encode || strcmp(encoderFor(s.vs->codecpar->codec_id), "libx264") != 0)))
        return own;
    for (unsigned i = 0; i < s.in->nb_streams; ++i) {
        const AVCodecParameters *p = s.in->streams[i]->codecpar;
        static const std::set<AVCodecID> known{AV_CODEC_ID_AAC, AV_CODEC_ID_MP3, AV_CODEC_ID_AC3, AV_CODEC_ID_EAC3, AV_CODEC_ID_OPUS, AV_CODEC_ID_FLAC, AV_CODEC_ID_ALAC};
        if (p->codec_type == AVMEDIA_TYPE_AUDIO && !known.count(p->codec_id))
            return "mkv";
    }
    return "mp4";
}

// Sound, subtitles and what else goes along unchanged: copied from the kept parts and moved to their new place.
class Followers
{
public:
    Followers(const Source &s, const std::vector<Range> &ranges, AVFormatContext *out, const std::map<int, int> &map)
        : m_s(s), m_ranges(ranges), m_out(out), m_map(map)
    {
        std::set<int> want;
        for (const auto &[from, to] : map)
            if (from != s.video) {
                want.insert(from);
                if (s.in->streams[from]->codecpar->codec_type == AVMEDIA_TYPE_AUDIO)
                    m_sound[from] = {};
            }
        const std::string kind = out->oformat->name;
        m_lead = kind == "mp4" || kind == "mov";
        if (!want.empty())
            m_in = s.only(want);
        if (m_in && ranges.front().from > 3)
            jump(ranges.front().from);
    }
    // writes everything up to this moment of the new video
    void upTo(double moment)
    {
        while (m_in && m_at < moment) {
            Packet pkt = newPacket();
            if (av_read_frame(m_in.get(), pkt.get()) < 0) {
                m_in.reset();
                return;
            }
            const auto to = m_map.find(pkt->stream_index);
            if (to == m_map.end() || pkt->stream_index == m_s.video || pkt->pts == AV_NOPTS_VALUE)
                continue;
            if (m_sound.count(pkt->stream_index))
                sound(pkt.get(), to->second);
            else
                other(pkt.get(), to->second);
        }
    }

private:
    struct Sound {
        bool begun = false;
        int64_t clock = 0;  // where the next packet goes, in the stream's time unit
        int64_t shift = 0;
        int64_t last = INT64_MIN;
        size_t range = SIZE_MAX;
        double at = 0;
    };
    void jump(double to)
    {
        av_seek_frame(m_in.get(), -1, int64_t((to - 1.0 + m_s.zero) * AV_TIME_BASE), AVSEEK_FLAG_BACKWARD);
    }
    void put(AVPacket *p, const AVStream *from, int to)
    {
        p->stream_index = to;
        p->pos = -1;
        av_packet_rescale_ts(p, from->time_base, m_out->streams[to]->time_base);
        check(av_interleaved_write_frame(m_out, p), "The file couldn't be written");
    }
    // Packets are whole or not at all, so a part's sound may start up to half a packet early or late. The next part is
    // measured against the clock of the new video again, so this never adds up.
    void sound(AVPacket *p, int to)
    {
        const AVStream *st = m_in->streams[p->stream_index];
        Sound &a = m_sound[p->stream_index];
        if (p->pts <= a.last)
            return; // read a second time, after a jump
        a.last = p->pts;
        const double tb = av_q2d(st->time_base), half = p->duration * tb / 2, t = p->pts * tb - m_s.zero;
        bool past = true; // of every part so far
        for (size_t i = a.range == SIZE_MAX ? 0 : a.range; i < m_ranges.size(); ++i) {
            const Range &r = m_ranges[i];
            const bool fresh = i != a.range;
            const double natural = t - r.from + r.start; // where it belongs exactly
            // Sound is decoded with the help of the packet before it. An MP4 can carry that one ahead of the start, unheard.
            const double ahead = a.begun || !m_lead ? half : r.from <= 0.001 ? INFINITY : 3 * half;
            if (fresh && natural < a.clock * tb - ahead) {
                past = false;
                if (i > 0 && r.from - t > 5)
                    leap(r.from);
                break; // before this part
            }
            int64_t shift = a.shift;
            if (fresh) // right behind the last packet, unless the source itself is silent here
                shift = p->pts - (natural > a.clock * tb + half || (!a.begun && (m_lead || natural > 0)) ? llround(natural / tb) : a.clock);
            if ((p->pts - shift) * tb + half > r.start + r.to - r.from)
                continue; // past this part: maybe in the next
            a.range = i;
            a.shift = shift;
            a.begun = true;
            p->pts -= shift;
            p->dts = p->pts;
            a.clock = p->pts + p->duration;
            a.at = a.clock * tb;
            past = false;
            put(p, st, to);
            break;
        }
        if (past)
            a.at = INFINITY;
        m_at = INFINITY;
        for (const auto &[index, s] : m_sound)
            m_at = std::min(m_at, s.at);
    }
    // the parts lie far apart: what is between them needn't be read
    void leap(double to)
    {
        if (m_sound.size() == 1 && m_leapt != to) {
            m_leapt = to;
            jump(to);
        }
    }
    void other(AVPacket *p, int to)
    {
        const AVStream *st = m_in->streams[p->stream_index];
        const double tb = av_q2d(st->time_base), t = p->pts * tb - m_s.zero, e = t + p->duration * tb;
        for (const Range &r : m_ranges) {
            const double from = std::max(t, r.from), until = std::min(e, r.to);
            if (until <= from && !(p->duration == 0 && t >= r.from && t < r.to))
                continue;
            Packet c(av_packet_clone(p));
            c->pts = c->dts = llround((from - r.from + r.start) / tb);
            c->duration = llround(std::max(0.0, until - from) / tb);
            put(c.get(), st, to);
        }
        if (m_sound.empty())
            m_at = t >= m_ranges.back().to ? INFINITY : 0;
    }
    const Source &m_s;
    const std::vector<Range> &m_ranges;
    AVFormatContext *m_out;
    const std::map<int, int> &m_map;
    In m_in;
    std::map<int, Sound> m_sound;
    double m_at = 0; // the sound is written up to here
    double m_leapt = -1;
    bool m_lead = false;
};

class Saver
{
public:
    Saver(const std::string &from, const std::string &to, const Wish &wish) : m_s(from), m_to(to), m_w(wish)
    {
        m_s.readFrames();
        if (m_w.keep.empty())
            m_w.keep.push_back({-1, INFINITY});
        const std::string end = endingOf(to);
        const bool holdsTurn = end == "mp4" || end == "m4v" || end == "mov" || end == "mkv";
        bool encode = m_w.crop[2] || m_w.size[0] || m_w.fps.num || m_w.orient.mirror || (m_w.orient.turn && !holdsTurn) || !m_s.canCopy();
        if (m_w.orient.turn && end == "mkv" && Orient::of(m_s.vs->codecpar).mirror)
            encode = true; // Matroska has a note for a turned picture, none for a mirrored one
        if (!encode && end != endingFor(m_s, false))
            encode = true;
        plan(encode);
        if (!encode && !m_s.canSplice())
            for (const Range &r : m_ranges)
                for (const Piece &p : r.pieces)
                    encode |= !p.copy;
        m_encode = encode;
    }
    void run()
    {
        if (m_encode) {
            writeEncoded();
        } else {
            for (Range &r : m_ranges)
                for (Piece &p : r.pieces) {
                    if (p.copy)
                        m_copied += p.to - p.from;
                    else
                        splice(p);
                }
            writeCopied();
        }
        // read back before anyone relies on it
        Source made(m_to);
        made.readFrames();
        if (made.list.size() != m_copied + m_encoded)
            throw Fail("The new file isn't complete");
        printf("done %zu %zu\n", m_copied, m_encoded);
    }

private:
    size_t frameAt(double s) const // the first frame at or after this moment (times come rounded)
    {
        return size_t(std::lower_bound(m_s.shown.begin(), m_s.shown.end(), s, [this](int64_t p, double v) { return m_s.seconds(p) < v - 0.0005; }) - m_s.shown.begin());
    }
    void plan(bool encode)
    {
        const std::vector<int64_t> &shown = m_s.shown;
        const std::vector<Entry> &list = m_s.list;
        const int64_t usual = shown.size() > 1 ? (shown.back() - shown.front()) / int64_t(shown.size() - 1) : 1;
        const int64_t last = std::max_element(list.begin(), list.end(), [](const Entry &a, const Entry &b) { return a.pts < b.pts; })->dur;
        const int64_t end = shown.back() + std::max<int64_t>(1, last > 0 ? last : usual);
        std::vector<int64_t> starts; // where a copy can start
        for (const Entry &e : list)
            if (e.clean)
                starts.push_back(e.pts);
        starts.push_back(end);
        const auto nearest = [&](int64_t t) {
            return *std::min_element(starts.begin(), starts.end(), [t](int64_t a, int64_t b) { return std::llabs(a - t) < std::llabs(b - t); });
        };
        int64_t out = 0, before = INT64_MIN;
        std::sort(m_w.keep.begin(), m_w.keep.end());
        for (const auto &[from, to] : m_w.keep) {
            const size_t i = frameAt(from), k = frameAt(to);
            if (i >= k)
                continue;
            int64_t a = shown[i], b = k < shown.size() ? shown[k] : end;
            if (m_w.snap && !encode) {
                if (i > 0)
                    a = nearest(a);
                b = nearest(b);
            }
            a = std::max(a, before);
            if (a >= b)
                continue;
            before = b;
            // Left as it is, the beginning keeps the moment before the first frame, and the end the sound after the last.
            const int64_t base = a == shown[0] ? std::min(a, int64_t(llround(m_s.zero / av_q2d(m_s.vs->time_base)))) : a;
            Range r{a, b, base, out, m_s.seconds(base), b == end ? INFINITY : m_s.seconds(b), out * av_q2d(m_s.vs->time_base), {}};
            out += b - base;
            if (encode)
                r.pieces.push_back({false, 0, 0, a, b, {}});
            else
                split(r);
            m_ranges.push_back(std::move(r));
        }
        if (m_ranges.empty())
            throw Fail("Nothing would be left of the video");
        m_total = out;
    }
    // A part of the video as pieces that can be copied, and the frames around them that have to be encoded.
    void split(Range &r) const
    {
        const std::vector<Entry> &list = m_s.list;
        size_t first = 0;
        // after an encoded piece H.264 needs a key frame of the strict kind
        while (first < list.size() && !(list[first].clean && list[first].pts >= r.a && (list[first].pts == r.a || !m_s.canSplice() || list[first].idr)))
            ++first;
        if (first == list.size() || list[first].pts >= r.b) {
            r.pieces.push_back({false, 0, 0, r.a, r.b, {}});
            return;
        }
        if (list[first].pts > r.a)
            r.pieces.push_back({false, 0, 0, r.a, list[first].pts, {}});
        // Frames are stored in another order than shown. The longest run of packets is copied that holds every frame up to
        // some moment and none after the end; the few frames that then lack are encoded.
        size_t stop = first;
        while (stop < list.size() && list[stop].pts < r.b)
            ++stop;
        int64_t later = INT64_MAX;
        for (size_t j = stop; j < list.size(); ++j)
            later = std::min(later, list[j].pts);
        std::vector<int64_t> most(stop - first + 1, INT64_MIN);
        for (size_t j = first; j < stop; ++j)
            most[j - first + 1] = std::max(most[j - first], list[j].pts);
        size_t e = stop;
        while (e > first && most[e - first] > later)
            later = std::min(later, list[--e].pts);
        r.pieces.push_back({true, first, e, 0, 0, {}});
        if (later < r.b)
            r.pieces.push_back({false, 0, 0, later, r.b, {}});
    }
    void progress(double done)
    {
        const int now = int(done * 200);
        if (now != m_told) {
            m_told = now;
            printf("progress %.3f\n", std::clamp(done, 0.0, 1.0));
            fflush(stdout);
        }
    }

    // The frames of one piece encoded so that they fit into the source's stream.
    void splice(Piece &p)
    {
        Codec enc;
        const AVCodecParameters *cp = m_s.vs->codecpar;
        auto keep = [&](AVPacket *o) {
            Bytes b;
            for (const Bytes &u : unitsOf(o->data, size_t(o->size))) {
                if ((u[0] & 31) == 6 && u.size() > 1 && u[1] == 5)
                    continue; // the encoder's note about itself
                for (int i = m_s.avcc.lengthSize; i--;)
                    b.push_back(uint8_t(u.size() >> (8 * i)));
                b.insert(b.end(), u.begin(), u.end());
            }
            Packet n = newPacket();
            check(av_new_packet(n.get(), int(b.size())), "Out of memory");
            memcpy(n->data, b.data(), b.size());
            n->pts = o->pts;
            n->flags = o->flags;
            p.made.push_back(std::move(n));
            ++m_encoded;
        };
        decode(m_s, p.a, p.b, 0, [&](AVFrame *f) {
            if (!enc) {
                enc.reset(avcodec_alloc_context3(avcodec_find_encoder_by_name("libx264")));
                likeFrame(enc.get(), f);
                if (f->width != cp->width || f->height != cp->height)
                    throw Fail("The picture changes its size inside the video");
                enc->time_base = m_s.vs->time_base;
                enc->framerate = m_s.vs->avg_frame_rate.num ? m_s.vs->avg_frame_rate : m_s.vs->r_frame_rate;
                // libx264 takes the profile from its own option only
                if (const char *profile = (cp->profile & 0xff) == 66 ? "baseline" : cp->profile == 77 ? "main" : nullptr)
                    av_opt_set(enc->priv_data, "profile", profile, 0);
                enc->gop_size = INT_MAX;
                // no more reordering than the source has: a player keeps room for exactly that much
                const int delay = cp->video_delay;
                enc->max_b_frames = delay > 1 ? 3 : delay ? 2 : 0;
                enc->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
                av_opt_set(enc->priv_data, "crf", "14", 0);
                av_opt_set(enc->priv_data, "preset", "medium", 0);
                av_opt_set(enc->priv_data, "b-pyramid", delay > 1 ? "normal" : "none", 0);
                av_opt_set(enc->priv_data, "x264-params", ("sps-id=" + std::to_string(m_s.freeNumber)).c_str(), 0);
                check(avcodec_open2(enc.get(), nullptr, nullptr), "The video couldn't be encoded");
                m_ownSets.assign(enc->extradata, enc->extradata + enc->extradata_size);
            }
            f->pict_type = AV_PICTURE_TYPE_NONE;
            check(avcodec_send_frame(enc.get(), f), "The video couldn't be encoded");
            drainEncoder(enc.get(), keep);
        });
        if (!enc)
            throw Fail("A part of the video couldn't be read");
        avcodec_send_frame(enc.get(), nullptr);
        drainEncoder(enc.get(), keep);
    }

    // The new file with a stream for everything that goes along; the video's own stream is described by the caller.
    AVStream *openOutput(const std::function<void(AVStream *)> &describe)
    {
        AVFormatContext *c = nullptr;
        const std::string end = endingOf(m_to);
        check(avformat_alloc_output_context2(&c, nullptr, end == "m4v" ? "mp4" : nullptr, ("file:" + m_to).c_str()), "This kind of file can't be written");
        m_out.reset(c);
        const bool sameKind = endingOf(m_s.path) == end;
        AVStream *mine = nullptr;
        std::vector<int> covers;
        for (unsigned i = 0; i < m_s.in->nb_streams; ++i) {
            const AVStream *s = m_s.in->streams[i];
            const AVMediaType t = s->codecpar->codec_type;
            const bool cover = int(i) != m_s.video && t == AVMEDIA_TYPE_VIDEO && s->disposition & AV_DISPOSITION_ATTACHED_PIC;
            const bool also = (t == AVMEDIA_TYPE_AUDIO && !m_w.mute) || (sameKind && (cover || t == AVMEDIA_TYPE_SUBTITLE || t == AVMEDIA_TYPE_ATTACHMENT));
            if (int(i) != m_s.video && !also)
                continue;
            AVStream *n = avformat_new_stream(c, nullptr);
            if (!n)
                throw Fail("Out of memory");
            n->disposition = s->disposition;
            av_dict_copy(&n->metadata, s->metadata, 0);
            if (int(i) == m_s.video) {
                mine = n;
                describe(n);
            } else {
                check(avcodec_parameters_copy(n->codecpar, s->codecpar), "Out of memory");
                n->time_base = s->time_base;
                n->avg_frame_rate = s->avg_frame_rate;
                if (cover)
                    covers.push_back(int(i));
                if (t != AVMEDIA_TYPE_ATTACHMENT && !cover)
                    m_map[int(i)] = n->index;
            }
            m_index[int(i)] = n->index;
            if (!sameKind)
                n->codecpar->codec_tag = 0; // the short name another kind of file has for it
        }
        av_dict_copy(&c->metadata, m_s.in->metadata, 0);
        chapters(c);
        check(avio_open(&c->pb, ("file:" + m_to).c_str(), AVIO_FLAG_WRITE), "The file couldn't be created");
        AVDictionary *o = nullptr;
        if (end == "mp4" || end == "m4v" || end == "mov")
            av_dict_set(&o, "movflags", "+faststart", 0); // plays while it is still loading, on the web
        const int r = avformat_write_header(c, &o);
        av_dict_free(&o);
        check(r, "The file couldn't be written");
        for (const int i : covers) {
            Packet p(av_packet_clone(&m_s.in->streams[i]->attached_pic));
            if (!p || !p->size)
                continue;
            p->stream_index = m_index[i];
            check(av_interleaved_write_frame(c, p.get()), "The file couldn't be written");
        }
        return mine;
    }
    void chapters(AVFormatContext *c)
    {
        for (unsigned i = 0; i < m_s.in->nb_chapters; ++i) {
            const AVChapter *old = m_s.in->chapters[i];
            const double from = old->start * av_q2d(old->time_base) - m_s.zero, to = old->end * av_q2d(old->time_base) - m_s.zero;
            for (const Range &r : m_ranges) {
                const double a = std::max(from, r.from), b = std::min(to, r.to);
                if (b - a < 0.001)
                    continue;
                auto *n = static_cast<AVChapter *>(av_mallocz(sizeof(AVChapter)));
                auto **all = static_cast<AVChapter **>(av_realloc_array(c->chapters, c->nb_chapters + 1, sizeof(AVChapter *)));
                if (!n || !all)
                    throw Fail("Out of memory");
                c->chapters = all;
                c->chapters[c->nb_chapters++] = n;
                n->id = c->nb_chapters;
                n->time_base = {1, 1000};
                n->start = llround((a - r.from + r.start) * 1000);
                n->end = llround((b - r.from + r.start) * 1000);
                av_dict_copy(&n->metadata, old->metadata, 0);
            }
        }
    }
    void finish()
    {
        check(av_write_trailer(m_out.get()), "The file couldn't be written");
        check(avio_closep(&m_out->pb), "The file couldn't be written"); // a full disk is often noticed only here
    }

    void writeCopied()
    {
        AVStream *ov = openOutput([this](AVStream *n) {
            const AVStream *s = m_s.vs;
            check(avcodec_parameters_copy(n->codecpar, s->codecpar), "Out of memory");
            n->time_base = s->time_base;
            n->avg_frame_rate = s->avg_frame_rate;
            n->r_frame_rate = s->r_frame_rate;
            n->sample_aspect_ratio = s->sample_aspect_ratio;
            if (!m_w.orient.none())
                m_w.orient.after(Orient::of(s->codecpar)).put(n->codecpar);
            if (!m_ownSets.empty()) {
                Avcc a = m_s.avcc;
                for (const Bytes &u : unitsOf(m_ownSets.data(), m_ownSets.size()))
                    if ((u[0] & 31) == 7 && u.size() > 3) {
                        a.sps.push_back(u);
                        // the header speaks for all sets: only the limits every one keeps, and the highest level
                        a.head[2] &= u[2];
                        a.head[3] = std::max(a.head[3], u[3]);
                    } else if ((u[0] & 31) == 8)
                        a.pps.push_back(u);
                const Bytes b = a.write();
                AVCodecParameters *cp = n->codecpar;
                av_freep(&cp->extradata);
                cp->extradata = static_cast<uint8_t *>(av_mallocz(b.size() + AV_INPUT_BUFFER_PADDING_SIZE));
                if (!cp->extradata)
                    throw Fail("Out of memory");
                cp->extradata_size = int(b.size());
                memcpy(cp->extradata, b.data(), b.size());
            }
        });
        // The times at which packets are decoded are made anew: the frames' times in order, moved back by as many frames
        // as the order of decoding is ahead of them.
        std::vector<int64_t> order;
        for (const Range &r : m_ranges)
            for (const Piece &p : r.pieces) {
                for (size_t i = p.from; i < p.to; ++i)
                    order.push_back(m_s.list[i].pts - r.base + r.out);
                for (const Packet &m : p.made)
                    order.push_back(m->pts - r.base + r.out);
            }
        std::vector<int64_t> sorted = order;
        std::sort(sorted.begin(), sorted.end());
        size_t delay = 0;
        for (size_t i = 0; i < order.size(); ++i)
            while (i >= delay && sorted[i - delay] > order[i])
                ++delay;
        const int64_t step = sorted.size() > 1 ? std::max<int64_t>(1, sorted[1] - sorted[0]) : 1;
        size_t n = 0;
        Followers others(m_s, m_ranges, m_out.get(), m_map);
        const auto put = [&](AVPacket *p) {
            const int64_t pts = order.at(n);
            p->pts = pts;
            p->dts = n >= delay ? sorted[n - delay] : sorted[0] - int64_t(delay - n) * step;
            const auto next = std::upper_bound(sorted.begin(), sorted.end(), pts);
            p->duration = (next == sorted.end() ? m_total : *next) - pts;
            others.upTo(p->dts * av_q2d(m_s.vs->time_base) + 0.5);
            p->stream_index = ov->index;
            p->pos = -1;
            av_packet_rescale_ts(p, m_s.vs->time_base, ov->time_base);
            check(av_interleaved_write_frame(m_out.get(), p), "The file couldn't be written");
            progress(double(++n) / double(order.size()));
        };
        In src = m_s.only({m_s.video});
        for (Range &r : m_ranges)
            for (Piece &p : r.pieces) {
                for (Packet &m : p.made)
                    put(m.get());
                if (!p.copy)
                    continue;
                Packet pkt = newPacket();
                m_s.find(src, p.from, pkt.get());
                for (size_t i = p.from; i < p.to;) {
                    if (pkt->stream_index == m_s.video && !(pkt->flags & AV_PKT_FLAG_DISCARD)) {
                        if (pkt->pts != m_s.list[i].pts)
                            throw Fail("The file changed while it was being read");
                        put(pkt.get());
                        ++i;
                    }
                    av_packet_unref(pkt.get());
                    if (i < p.to)
                        check(av_read_frame(src.get(), pkt.get()), "The file couldn't be read");
                }
            }
        others.upTo(INFINITY);
        finish();
    }

    void writeEncoded()
    {
        const Orient whole = m_w.orient.after(Orient::of(m_s.vs->codecpar)); // turned for good, no note about it left
        Graph graph;
        AVFilterContext *in = nullptr, *out = nullptr;
        Codec enc;
        AVStream *ov = nullptr;
        std::unique_ptr<Followers> others;
        size_t expected = 0;
        for (const Range &r : m_ranges)
            expected += size_t(std::lower_bound(m_s.shown.begin(), m_s.shown.end(), r.b) - std::lower_bound(m_s.shown.begin(), m_s.shown.end(), r.a));
        size_t taken = 0;
        int width = 0, height = 0, format = -1;

        const auto put = [&](AVPacket *p) {
            others->upTo(p->dts * av_q2d(enc->time_base) + 0.5);
            const double end = m_total * av_q2d(m_s.vs->time_base);
            if (p->duration <= 0)
                p->duration = std::max<int64_t>(1, std::min<int64_t>(llround(end / av_q2d(enc->time_base)) - p->pts, llround(1 / av_q2d(enc->framerate) / av_q2d(enc->time_base))));
            p->stream_index = ov->index;
            av_packet_rescale_ts(p, enc->time_base, ov->time_base);
            check(av_interleaved_write_frame(m_out.get(), p), "The file couldn't be written");
            ++m_encoded;
        };
        Frame made(av_frame_alloc());
        const auto drain = [&] {
            while (true) {
                const int r = av_buffersink_get_frame(out, made.get());
                if (r == AVERROR(EAGAIN) || r == AVERROR_EOF)
                    return;
                check(r, "The picture couldn't be changed");
                if (!enc) {
                    enc = encoder(made.get(), av_buffersink_get_time_base(out));
                    ov = openOutput([&](AVStream *n) {
                        check(avcodec_parameters_from_context(n->codecpar, enc.get()), "Out of memory");
                        if (n->codecpar->codec_id == AV_CODEC_ID_HEVC && endingOf(m_to) != "mkv")
                            n->codecpar->codec_tag = MKTAG('h', 'v', 'c', '1'); // the name Apple's players look for
                        n->time_base = enc->time_base;
                        n->avg_frame_rate = m_w.fps.num ? m_w.fps : m_s.vs->avg_frame_rate;
                        n->sample_aspect_ratio = enc->sample_aspect_ratio;
                    });
                    others = std::make_unique<Followers>(m_s, m_ranges, m_out.get(), m_map);
                }
                made->pict_type = AV_PICTURE_TYPE_NONE;
                check(avcodec_send_frame(enc.get(), made.get()), "The video couldn't be encoded");
                drainEncoder(enc.get(), put);
                av_frame_unref(made.get());
            }
        };
        for (const Range &r : m_ranges)
            decode(m_s, r.a, r.b, 0, [&](AVFrame *f) {
                if (!graph) {
                    width = f->width;
                    height = f->height;
                    format = f->format;
                    graph = filters(f, whole, &in, &out);
                }
                if (f->width != width || f->height != height || f->format != format)
                    throw Fail("The picture changes its size inside the video");
                f->pts = f->pts - r.base + r.out;
                check(av_buffersrc_add_frame_flags(in, f, AV_BUFFERSRC_FLAG_KEEP_REF), "The picture couldn't be changed");
                drain();
                progress(double(++taken) / double(expected));
            });
        if (!graph)
            throw Fail("No frame of the video could be read");
        check(av_buffersrc_close(in, m_total, 0), "The picture couldn't be changed");
        drain();
        if (!enc)
            throw Fail("No frame of the video could be read");
        avcodec_send_frame(enc.get(), nullptr);
        drainEncoder(enc.get(), put);
        others->upTo(INFINITY);
        finish();
    }
    Graph filters(const AVFrame *f, const Orient &whole, AVFilterContext **in, AVFilterContext **out) const
    {
        Graph g(avfilter_graph_alloc());
        *in = avfilter_graph_alloc_filter(g.get(), avfilter_get_by_name("buffer"), "in");
        *out = avfilter_graph_alloc_filter(g.get(), avfilter_get_by_name("buffersink"), "out");
        if (!*in || !*out)
            throw Fail("Out of memory");
        AVBufferSrcParameters *p = av_buffersrc_parameters_alloc();
        p->format = f->format;
        p->time_base = m_s.vs->time_base;
        p->width = f->width;
        p->height = f->height;
        p->sample_aspect_ratio = f->sample_aspect_ratio;
        p->frame_rate = m_s.vs->avg_frame_rate;
        p->color_space = f->colorspace;
        p->color_range = f->color_range;
        const int r = av_buffersrc_parameters_set(*in, p);
        av_free(p);
        check(r, "The picture couldn't be changed");
        check(avfilter_init_str(*in, nullptr), "The picture couldn't be changed");
        check(avfilter_init_str(*out, nullptr), "The picture couldn't be changed");

        // the colours of two or four neighbouring pixels are stored together, so sides have to be even
        const AVPixFmtDescriptor *d = av_pix_fmt_desc_get(AVPixelFormat(f->format));
        const int even = d && d->nb_components > 1 && (d->log2_chroma_w || d->log2_chroma_h) ? ~1 : ~0;
        int w = whole.turn % 2 ? f->height : f->width, h = whole.turn % 2 ? f->width : f->height;
        std::string text = whole.filters();
        const int *c = m_w.crop;
        const int x = std::clamp(c[0], 0, w - 1) & even, y = std::clamp(c[1], 0, h - 1) & even;
        // VP8 and VP9 can keep an odd side that is there; the others can't
        const int all = strncmp(codec()->name, "libvpx", 6) ? even : ~0;
        const int cw = c[2] ? std::min(c[2], w - x) & even : w & all, ch = c[2] ? std::min(c[3], h - y) & even : h & all;
        if (cw < 2 || ch < 2)
            throw Fail("The crop is too small");
        if (cw != w || ch != h)
            text += "crop=" + std::to_string(cw) + ":" + std::to_string(ch) + ":" + std::to_string(x) + ":" + std::to_string(y) + ":exact=1,";
        if (m_w.size[0]) {
            const int sw = std::max(2, m_w.size[0] & even), sh = std::max(2, m_w.size[1] & even);
            if (sw != cw || sh != ch)
                text += "scale=" + std::to_string(sw) + ":" + std::to_string(sh) + ":flags=lanczos+accurate_rnd+full_chroma_int,setsar=1,";
        }
        if (m_w.fps.num)
            text += "fps=" + std::to_string(m_w.fps.num) + "/" + std::to_string(m_w.fps.den) + ",";
        text += "format=" + formatName(AVPixelFormat(f->format));
        AVFilterInOut *start = avfilter_inout_alloc(), *stop = avfilter_inout_alloc();
        start->name = av_strdup("in");
        start->filter_ctx = *in;
        stop->name = av_strdup("out");
        stop->filter_ctx = *out;
        const int q = avfilter_graph_parse_ptr(g.get(), text.c_str(), &stop, &start, nullptr);
        avfilter_inout_free(&start);
        avfilter_inout_free(&stop);
        check(q, "The picture couldn't be changed");
        check(avfilter_graph_config(g.get(), nullptr), "The picture couldn't be changed");
        return g;
    }
    const AVCodec *codec() const { return avcodec_find_encoder_by_name(encoderFor(m_s.vs->codecpar->codec_id)); }
    // the source's pixel format, or the nearest one the encoder takes
    std::string formatName(AVPixelFormat f) const
    {
        const void *all = nullptr;
        if (avcodec_get_supported_config(nullptr, codec(), AV_CODEC_CONFIG_PIX_FORMAT, 0, &all, nullptr) >= 0 && all)
            f = avcodec_find_best_pix_fmt_of_list(static_cast<const AVPixelFormat *>(all), f, 0, nullptr);
        return av_get_pix_fmt_name(f);
    }
    Codec encoder(const AVFrame *f, AVRational timeBase) const
    {
        const AVCodec *c = codec();
        const std::string name = c->name;
        Codec enc(avcodec_alloc_context3(c));
        likeFrame(enc.get(), f);
        enc->time_base = timeBase;
        enc->framerate = m_w.fps.num ? m_w.fps : m_s.vs->avg_frame_rate.num ? m_s.vs->avg_frame_rate : AVRational{30, 1};
        enc->flags |= AV_CODEC_FLAG_GLOBAL_HEADER; // both kinds of file keep the header apart
        void *o = enc->priv_data;
        // near the point where the eye finds no difference to the source
        if (name == "libx264") {
            av_opt_set(o, "crf", "17", 0);
            av_opt_set(o, "preset", "medium", 0);
        } else if (name == "libx265") {
            av_opt_set(o, "crf", "18", 0);
            av_opt_set(o, "preset", "medium", 0);
            av_opt_set(o, "x265-params", "log-level=error", 0);
        } else if (name == "libsvtav1") {
            av_opt_set(o, "crf", "20", 0);
            av_opt_set(o, "preset", "7", 0);
        } else {
            enc->bit_rate = name == "libvpx" ? 40000000 : 0; // for VP8 the quality counts only below a bit rate
            av_opt_set(o, "crf", name == "libvpx" ? "6" : "18", 0);
            av_opt_set(o, "deadline", "good", 0);
            av_opt_set(o, "cpu-used", name == "libvpx" ? "3" : "4", 0);
            if (name != "libvpx")
                av_opt_set(o, "row-mt", "1", 0);
        }
        check(avcodec_open2(enc.get(), c, nullptr), "The video couldn't be encoded");
        return enc;
    }

    Source m_s;
    std::string m_to;
    Wish m_w;
    std::vector<Range> m_ranges;
    int64_t m_total = 0; // the length of the new video
    bool m_encode = false;
    Bytes m_ownSets; // the parameter sets of the encoded pieces
    Out m_out;
    std::map<int, int> m_map;   // streams that go along: number in the source, number in the new file
    std::map<int, int> m_index; // the same for every stream
    size_t m_copied = 0, m_encoded = 0;
    int m_told = -1;
};

void probe(const std::string &path)
{
    Source s(path);
    s.readFrames();
    const AVCodecParameters *cp = s.vs->codecpar;
    const AVRational rate = s.vs->avg_frame_rate.num ? s.vs->avg_frame_rate : s.vs->r_frame_rate;
    int sounds = 0;
    for (unsigned i = 0; i < s.in->nb_streams; ++i)
        sounds += s.in->streams[i]->codecpar->codec_type == AVMEDIA_TYPE_AUDIO;
    const bool side = Orient::of(cp).turn % 2; // the numbers are those of the picture as it is shown
    const AVRational sar = av_guess_sample_aspect_ratio(s.in.get(), s.vs, nullptr);
    const double shape = sar.num > 0 && sar.den > 0 ? av_q2d(sar) : 1;
    const AVPixFmtDescriptor *d = av_pix_fmt_desc_get(AVPixelFormat(cp->format));
    const bool copy = s.canCopy() && endingFor(s, false) == endingOf(path);
    printf("codec %s\nsplice %d\ncopy %d\nturns %d\nrate %.6f\nsound %d\nending %s\nending-encoded %s\nwidth %d\nheight %d\nshape %.6f\neven %d\nframes %zu\n", avcodec_get_name(cp->codec_id),
           copy && s.canSplice(), copy, copy && endingOf(path) != "webm" && !(endingOf(path) == "mkv" && Orient::of(cp).mirror), rate.den ? av_q2d(rate) : 0.0, sounds, endingFor(s, false).c_str(), endingFor(s, true).c_str(),
           side ? cp->height : cp->width, side ? cp->width : cp->height, side ? 1 / shape : shape, !d || d->log2_chroma_w || d->log2_chroma_h, s.shown.size());
    // for every frame, in the order shown: its time, and whether a copy can start with it
    std::set<int64_t> starts;
    for (const Entry &e : s.list)
        if (e.clean && (e.idr || !s.canSplice()))
            starts.insert(e.pts);
    std::vector<double> times;
    std::vector<char> can;
    for (const int64_t t : s.shown) {
        times.push_back(s.seconds(t));
        can.push_back(char(starts.count(t)));
    }
    fwrite(times.data(), sizeof(double), times.size(), stdout);
    fwrite(can.data(), 1, can.size(), stdout);
}

// Small pictures for the strip: from the nearest key frame when there is one close by, else decoded up to the moment.
void strip(const std::string &path, int count, int height, std::vector<std::pair<double, double>> parts)
{
    Source s(path);
    const double length = s.in->duration > 0 ? s.in->duration / double(AV_TIME_BASE) : 0;
    if (length <= 0 || count < 1 || height < 8 || count > 500 || height > 500)
        throw Fail("There is nothing to show");
    if (parts.empty())
        parts.push_back({0, length});
    double all = 0;
    for (const auto &[from, to] : parts)
        all += to - from;
    const Orient turned = Orient::of(s.vs->codecpar);
    Codec dec(avcodec_alloc_context3(avcodec_find_decoder(s.vs->codecpar->codec_id)));
    check(avcodec_parameters_to_context(dec.get(), s.vs->codecpar), "The video can't be read");
    dec->pkt_timebase = s.vs->time_base;
    dec->thread_count = 2;
    dec->skip_loop_filter = AVDISCARD_ALL; // not seen at this size
    dec->flags2 |= AV_CODEC_FLAG2_FAST;
    check(avcodec_open2(dec.get(), nullptr, nullptr), "The video can't be read");
    In src = s.only({s.video});
    Packet pkt = newPacket();
    Frame f(av_frame_alloc());
    std::unique_ptr<SwsContext, ScaleFree> sws;
    int next = 0;
    const auto place = [&](int i) { // the moment, and where its part starts
        double in = all * (i + 0.5) / count;
        for (const auto &[from, to] : parts) {
            if (in < to - from)
                return std::pair(from + in, from);
            in -= to - from;
        }
        return std::pair(parts.back().second, parts.back().first);
    };
    const auto when = [&](int i) { return place(i).first; };
    double sought = -1;
    bool end = false, landed = false;
    Frame before(av_frame_alloc()); // the frame decoded last: it is shown until the next one comes
    double beforeAt = 0;
    const auto put = [&](const AVFrame *pic, double t, const std::function<bool(int)> &wanted) {
        if (next >= count || !wanted(next))
            return;
        sought = t;
        const AVRational sar = pic->sample_aspect_ratio.num ? pic->sample_aspect_ratio : AVRational{1, 1};
        // the height asked for is that of the picture as it is shown
        const double shape = pic->width * av_q2d(sar) / pic->height;
        const int h = turned.turn % 2 ? std::max(2, int(height / shape)) : height, w = turned.turn % 2 ? height : std::max(2, int(height * shape));
        sws.reset(sws_getCachedContext(sws.release(), pic->width, pic->height, AVPixelFormat(pic->format), w, h, AV_PIX_FMT_BGR0, SWS_AREA, nullptr, nullptr, nullptr));
        if (!sws)
            throw Fail("The picture can't be shown");
        Bytes px(size_t(w) * size_t(h) * 4);
        uint8_t *to[4] = {px.data()};
        const int stride[4] = {w * 4};
        sws_scale(sws.get(), pic->data, pic->linesize, 0, pic->height, to, stride);
        while (next < count && wanted(next)) {
            printf("pic %d %d %d %d %d\n", next, w, h, turned.turn, int(turned.mirror));
            fwrite(px.data(), 1, px.size(), stdout);
            ++next;
        }
        fflush(stdout);
    };
    while (next < count && !end) {
        // far to go: from the last key frame before it
        if (when(next) - sought > 4 || sought < 0) {
            av_seek_frame(src.get(), s.video, int64_t((when(next) + s.zero) / av_q2d(s.vs->time_base)), AVSEEK_FLAG_BACKWARD);
            avcodec_flush_buffers(dec.get());
            av_frame_unref(before.get());
            sought = when(next);
            landed = true;
        }
        if (av_read_frame(src.get(), pkt.get()) < 0) {
            avcodec_send_packet(dec.get(), nullptr);
            end = true;
        } else if (pkt->stream_index == s.video) {
            avcodec_send_packet(dec.get(), pkt.get()); // a damaged packet only costs its picture
        }
        av_packet_unref(pkt.get());
        while (next < count && avcodec_receive_frame(dec.get(), f.get()) >= 0) {
            const double t = s.seconds(f->best_effort_timestamp);
            if (before->buf[0])
                put(before.get(), beforeAt, [&](int i) { return when(i) < t - 0.0005; });
            else // nothing earlier is there
                put(f.get(), t, [&](int i) { return when(i) < t - 0.0005; });
            // the key frame a jump landed on will do when it is near enough: decoding on from there can take seconds
            if (landed)
                put(f.get(), t, [&](int i) { return t >= when(i) - all / count / 2 && t >= place(i).second - 0.0005; });
            landed = false;
            av_frame_unref(before.get());
            av_frame_move_ref(before.get(), f.get());
            beforeAt = t;
        }
    }
    if (before->buf[0])
        put(before.get(), beforeAt, [](int) { return true; });
}

int usage()
{
    fprintf(stderr, "usage: starview-save IN OUT [--keep FROM TO]... [--turn N] [--mirror] [--crop X Y W H] [--size W H] [--fps N D] [--mute] [--snap]\n");
    return 2;
}
}

int main(int argc, char **argv)
{
    av_log_set_level(AV_LOG_ERROR);
    setpriority(PRIO_PROCESS, 0, 5); // whatever else runs comes first
    const std::vector<std::string> a(argv + 1, argv + argc);
    try {
        if (a.size() == 2 && a[0] == "--probe") {
            probe(a[1]);
            return 0;
        }
        if (a.size() >= 4 && a.size() % 2 == 0 && a[0] == "--strip") {
            std::vector<std::pair<double, double>> parts;
            for (size_t i = 4; i < a.size(); i += 2) {
                parts.push_back({std::stod(a[i]), std::stod(a[i + 1])});
                if (!(parts.back().first < parts.back().second))
                    return usage();
            }
            strip(a[1], std::stoi(a[2]), std::stoi(a[3]), parts);
            return 0;
        }
        if (a.size() < 2)
            return usage();
        Wish w;
        for (size_t i = 2; i < a.size(); ++i) {
            const auto next = [&] {
                if (++i >= a.size())
                    throw std::invalid_argument("missing number");
                return a[i];
            };
            if (a[i] == "--keep") {
                const double from = std::stod(next()), to = std::stod(next());
                w.keep.push_back({from, to});
            } else if (a[i] == "--turn") {
                w.orient.turn = std::stoi(next()) & 3;
            } else if (a[i] == "--mirror") {
                w.orient.mirror = true;
            } else if (a[i] == "--crop") {
                for (int &n : w.crop)
                    n = std::stoi(next());
            } else if (a[i] == "--size") {
                for (int &n : w.size)
                    n = std::stoi(next());
            } else if (a[i] == "--fps") {
                w.fps.num = std::stoi(next());
                w.fps.den = std::stoi(next());
            } else if (a[i] == "--mute") {
                w.mute = true;
            } else if (a[i] == "--snap") {
                w.snap = true;
            } else {
                return usage();
            }
        }
        if (w.fps.den < 1 || w.fps.num < 0 || w.size[0] < 0 || w.size[1] < 0 || w.crop[2] < 0 || w.crop[3] < 0)
            return usage();
        Saver(a[0], a[1], w).run();
        return 0;
    } catch (const std::invalid_argument &) {
        return usage();
    } catch (const std::out_of_range &) {
        return usage();
    } catch (const std::exception &e) {
        fprintf(stderr, "%s\n", e.what());
        return 1;
    }
}
