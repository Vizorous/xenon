// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// An axisymmetric drop on a free surface. All distances are in points.
#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_WATER_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_WATER_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <vector>

namespace xn_water {

inline double smooth(double lo, double hi, double x) {
  const double u = std::clamp((x - lo) / (hi - lo), 0.0, 1.0);
  return u * u * (3.0 - 2.0 * u);
}

struct Sample {
  float shift;     // Signed radial refraction in points.
  float focus;     // Convergence of refracted rays.
  float arrived;   // Fraction of the wave energy that has passed here.
};

class Drop {
 public:
  static constexpr double duration = 3.15;
  static constexpr int hz = 120;
  static constexpr int radius = 512;
  using Row = std::array<Sample, radius + 1>;

  Drop() : frames_(ticks + 1) {
    // Fourier-Bessel expansion of a Gaussian impact velocity. For a radial
    // mode J0(kr), the negative radial derivative is k J1(kr). Store the
    // slope directly so the image can be refracted without differencing
    // noisy heights. k is sampled at the midpoint of each frequency bin.
    constexpr double depth = 29, capillaryLength = 4, impactWidth = 17;
    constexpr double gravity = 448.0 * 448.0 / depth;
    constexpr double viscosity = 28, dk = 0.002;
    std::array<double, radius + 1> distance;
    for (int r = 0; r <= radius; ++r) {
      // Compress the initial impact and stretch the outer surface. A unit
      // wavelength spans 0.61 screen points at the centre, 1.49 at r=460.
      distance[r] = 520 * std::log1p(r / 316.0);
    }
    using Profile = std::array<float, radius + 1>;
    std::vector<Profile> slopes(ticks + 1);
    for (int m = 0; m < 160; ++m) {
      const double k = (m + 0.5) * dk;
      const double omega = std::sqrt(gravity * k * (1 + capillaryLength * capillaryLength * k * k)
                                     * std::tanh(k * depth));
      const double strength = 5e6 * k * k * dk * std::exp(-0.5 * impactWidth * impactWidth * k * k) / omega;
      Profile basis;
      for (int r = 0; r <= radius; ++r) {
        basis[r] = strength * ::j1(k * distance[r]);
      }
      for (int t = 1; t <= ticks; ++t) {
        const double age = double(t) / hz;
        const float weight = std::sin(omega * age) * std::exp(-2 * viscosity * k * k * age);
        for (int r = 0; r <= radius; ++r) {
          slopes[t][r] += weight * basis[r];
        }
      }
    }

    // Integrate the passing waves once, independent of the display frame
    // rate. Normalising separately per radius lets weaker crests finish
    // the far corners. No timer or hard-coded sequence of edge reveals.
    for (int r = 0; r <= radius; ++r) {
      double energy = 0;
      const double gain = 1 + 0.018 * distance[r];
      for (int t = 1; t <= ticks; ++t) {
        Sample& v = frames_[t][r];
        const double decay = 1 - smooth(2.65, duration, double(t) / hz);
        v.shift = 19 * std::tanh(slopes[t][r] * gain / 19) * decay;
        energy += v.shift * v.shift;
        v.arrived = energy;
      }
      for (auto& row : frames_) {
        row[r].arrived = energy > 0 ? row[r].arrived / energy : 0;
      }
    }
    for (auto& row : frames_) {
      row[0].arrived = row[1].arrived;
      for (int r = 1; r < radius; ++r) {
        row[r].focus = (row[r-1].shift - row[r+1].shift) * 0.5f - row[r].shift / r;
      }
      row[0].focus = -2 * row[1].shift;
    }
  }

  Row at(double age) const {
    const double pos = std::clamp(age * hz, 0.0, double(ticks));
    const int t = std::min(int(pos), ticks - 1);
    const float f = pos - t;
    Row result;
    for (int r = 0; r <= radius; ++r) {
      const auto& a = frames_[t][r];
      const auto& b = frames_[t+1][r];
      result[r] = {a.shift + f * (b.shift - a.shift),
                   a.focus + f * (b.focus - a.focus),
                   a.arrived + f * (b.arrived - a.arrived)};
    }
    return result;
  }

 private:
  static constexpr int ticks = int(duration * hz + 0.5);
  std::vector<Row> frames_;
};

}  // namespace xn_water

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_WATER_H_
