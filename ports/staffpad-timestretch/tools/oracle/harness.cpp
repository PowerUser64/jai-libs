// SPDX-License-Identifier: GPL-2.0-or-later
// Reference harness: runs Audacity's own StaffPad code on raw float32 files, for tools/make_golden.jai and
// tools/compare.jai. It is a maintainer's tool: nothing a consumer of the module builds or runs.
//
//   harness wrapper IN OUT channels sample_rate time pitch formants out_frames block
//       Audacity's StaffPadTimeAndPitch, pulling from IN (zeros after its end), GetSamples in `block` frames.
//   harness core IN OUT channels fft_size time pitch imaging feed_block
//       staffpad::TimeAndPitch directly: feed `feed_block` frames at a time, retrieving everything available.
//   harness reset IN OUT channels fft_size time pitch imaging feed_block
//       As `core`, but run over the input, then reset() and run over it again; OUT holds only the second run.
//   harness dynamic IN OUT channels fft_size time pitch imaging feed_block time2 pitch2
//       As `core`, but with setTimeStretchAndPitchFactor(time2, pitch2) halfway through the input.
//   harness pitchshift IN OUT channels fft_size pitch feed_block
//       processPitchShift, in place, one block at a time; incomplete last block dropped.
//   harness latency fft_size stretch
//       Prints getLatencySamples and getLatencySamplesForStretchRatio.
//
// IN and OUT are interleaved native-endian float32.
#include "StaffPadTimeAndPitch.h"
#include "StaffPad/TimeAndPitch.h"
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

static std::vector<float> readAll(const char* path)
{
   FILE* f = fopen(path, "rb");
   if (!f) { perror(path); exit(2); }
   fseek(f, 0, SEEK_END);
   const long size = ftell(f);
   fseek(f, 0, SEEK_SET);
   std::vector<float> v(size / sizeof(float));
   if (fread(v.data(), sizeof(float), v.size(), f) != v.size()) { perror(path); exit(2); }
   fclose(f);
   return v;
}

static void writeAll(const char* path, const std::vector<float>& v)
{
   FILE* f = fopen(path, "wb");
   if (!f) { perror(path); exit(2); }
   fwrite(v.data(), sizeof(float), v.size(), f);
   fclose(f);
}

struct FileSource final : TimeAndPitchSource
{
   const std::vector<float>& data;
   size_t channels, pos = 0;
   FileSource(const std::vector<float>& d, size_t c) : data(d), channels(c) {}
   void Pull(float* const* out, size_t n) override
   {
      const size_t frames = data.size() / channels;
      for (size_t i = 0; i < n; ++i, ++pos)
         for (size_t c = 0; c < channels; ++c)
            out[c][i] = pos < frames ? data[pos * channels + c] : 0.f;
   }
};

static std::vector<float> runCore(staffpad::TimeAndPitch& tp, const std::vector<float>& in, int channels, int feed,
                                  double time2 = 0, double pitch2 = 0)
{
   std::vector<float> out;
   std::vector<float> a(feed), b(feed), oa(feed), ob(feed);
   const size_t frames = in.size() / channels;
   for (size_t pos = 0; pos < frames;)
   {
      const int n = int(std::min<size_t>(feed, frames - pos));
      if (time2 > 0 && pos >= frames / 2)
      {
         tp.setTimeStretchAndPitchFactor(time2, pitch2);
         time2 = 0;
      }
      for (int i = 0; i < n; ++i)
      {
         a[i] = in[(pos + i) * channels];
         if (channels == 2) b[i] = in[(pos + i) * channels + 1];
      }
      float* ip[2] = { a.data(), b.data() };
      tp.feedAudio(ip, n);
      pos += n;
      while (tp.getNumAvailableOutputSamples() > 0)
      {
         const int m = std::min(tp.getNumAvailableOutputSamples(), feed);
         float* op[2] = { oa.data(), ob.data() };
         tp.retrieveAudio(op, m);
         for (int i = 0; i < m; ++i)
         {
            out.push_back(oa[i]);
            if (channels == 2) out.push_back(ob[i]);
         }
      }
   }
   return out;
}

int main(int argc, char** argv)
{
   const std::string mode = argc > 1 ? argv[1] : "";
   if (mode == "latency" && argc == 4)
   {
      staffpad::TimeAndPitch tp(atoi(argv[2]));
      tp.setup(1, 1024);
      printf("%d %d\n", tp.getLatencySamples(), tp.getLatencySamplesForStretchRatio(float(atof(argv[3]))));
      return 0;
   }
   if (mode == "wrapper" && argc == 11)
   {
      const auto in = readAll(argv[2]);
      const int channels = atoi(argv[4]), rate = atoi(argv[5]);
      TimeAndPitchInterface::Parameters params;
      params.timeRatio = atof(argv[6]);
      params.pitchRatio = atof(argv[7]);
      params.preserveFormants = atoi(argv[8]) != 0;
      const size_t frames = strtoull(argv[9], nullptr, 10), block = strtoull(argv[10], nullptr, 10);
      FileSource source(in, channels);
      StaffPadTimeAndPitch stretcher(rate, channels, source, params);
      std::vector<float> a(block), b(block), out;
      out.reserve(frames * channels);
      for (size_t done = 0; done < frames;)
      {
         const size_t n = std::min(block, frames - done);
         float* op[2] = { a.data(), b.data() };
         stretcher.GetSamples(op, n);
         for (size_t i = 0; i < n; ++i)
         {
            out.push_back(a[i]);
            if (channels == 2) out.push_back(b[i]);
         }
         done += n;
      }
      writeAll(argv[3], out);
      return 0;
   }
   if ((mode == "core" || mode == "reset") && argc == 10)
   {
      const auto in = readAll(argv[2]);
      const int channels = atoi(argv[4]), feed = atoi(argv[9]);
      staffpad::TimeAndPitch tp(atoi(argv[5]), atoi(argv[8]) != 0);
      tp.setup(channels, feed);
      tp.setTimeStretchAndPitchFactor(atof(argv[6]), atof(argv[7]));
      auto out = runCore(tp, in, channels, feed);
      if (mode == "reset")
      {
         tp.reset();
         tp.setTimeStretchAndPitchFactor(atof(argv[6]), atof(argv[7]));
         out = runCore(tp, in, channels, feed);
      }
      writeAll(argv[3], out);
      return 0;
   }
   if (mode == "dynamic" && argc == 12)
   {
      const auto in = readAll(argv[2]);
      const int channels = atoi(argv[4]), feed = atoi(argv[9]);
      staffpad::TimeAndPitch tp(atoi(argv[5]), atoi(argv[8]) != 0);
      tp.setup(channels, feed);
      tp.setTimeStretchAndPitchFactor(atof(argv[6]), atof(argv[7]));
      writeAll(argv[3], runCore(tp, in, channels, feed, atof(argv[10]), atof(argv[11])));
      return 0;
   }
   if (mode == "pitchshift" && argc == 8)
   {
      const auto in = readAll(argv[2]);
      const int channels = atoi(argv[4]), feed = atoi(argv[7]);
      const double pitch = atof(argv[6]);
      staffpad::TimeAndPitch tp(atoi(argv[5]));
      tp.setup(channels, feed);
      std::vector<float> a(feed), b(feed), out;
      const size_t frames = in.size() / channels;
      for (size_t pos = 0; pos + feed <= frames; pos += feed)
      {
         for (int i = 0; i < feed; ++i)
         {
            a[i] = in[(pos + i) * channels];
            if (channels == 2) b[i] = in[(pos + i) * channels + 1];
         }
         float* p[2] = { a.data(), b.data() };
         tp.processPitchShift(p, feed, pitch);
         for (int i = 0; i < feed; ++i)
         {
            out.push_back(a[i]);
            if (channels == 2) out.push_back(b[i]);
         }
      }
      writeAll(argv[3], out);
      return 0;
   }
   fprintf(stderr, "usage: see the comment at the top of harness.cpp\n");
   return 2;
}
