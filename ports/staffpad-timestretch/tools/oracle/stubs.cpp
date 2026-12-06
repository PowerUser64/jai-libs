// SPDX-License-Identifier: GPL-2.0-or-later
// Replaces the two translation units of lib-time-and-pitch that pull in wxWidgets and Audacity's preferences. With
// no tuning files, upstream's versions return exactly these empty values, so behaviour is unchanged.
#include "TimeAndPitchExperimentalSettings.h"
std::string TimeAndPitchExperimentalSettings::GetLogDir() { return {}; }
std::optional<int> TimeAndPitchExperimentalSettings::GetLogSample(int) { return {}; }
std::optional<double> TimeAndPitchExperimentalSettings::GetCutoffQuefrencyOverride() { return {}; }
std::optional<int> TimeAndPitchExperimentalSettings::GetFftSizeOverride() { return {}; }
std::optional<bool> TimeAndPitchExperimentalSettings::GetReduceImagingOverride() { return {}; }
