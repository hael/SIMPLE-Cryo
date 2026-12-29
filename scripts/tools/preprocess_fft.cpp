// Offline check of centred movie transforms. No SIMPLE process or device is opened.
// Input is a sequence of real32 frames with X contiguous. Optional candidate files
// contain the cropped complex64 half spectra and the centred real32 inverses.
#include <fftw3.h>
#include <mlx/3rdparty/pocketfft.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <complex>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <limits>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
using Clock = std::chrono::steady_clock;
using Complex = std::complex<double>;
using Single = std::complex<float>;
using Plan = std::unique_ptr<fftwf_plan_s, decltype(&fftwf_destroy_plan)>;
static_assert(sizeof(float) == 4 && sizeof(Single) == 8);

int dimension(const std::string &text) {
    size_t end;
    int n = std::stoi(text, &end);
    if (end != text.size() || n < 2 || n % 2) throw std::runtime_error("expected positive even dimensions");
    return n;
}

struct Grid {
    int x, y, stride;
    size_t pixels, half;
    Grid(int width, int height) : x(width), y(height), stride(width/2 + 1),
        pixels(size_t(x)*y), half(size_t(stride)*y) {
        if (pixels > std::numeric_limits<int>::max()) throw std::runtime_error("grid too large");
    }
};

template<class A, class B>
void centre(const Grid &g, const std::vector<A> &src, std::vector<B> &dest) {
    for (int j = 0; j < g.y; ++j) {
        size_t row = (size_t(j) + g.y/2) % g.y * g.x;
        for (int i = 0; i < g.x; ++i)
            dest[size_t(j)*g.x+i] = src[row + (size_t(i) + g.x/2) % g.x];
    }
}

// Evaluate in double, selecting signed Y modes explicitly including the negative Nyquist row.
void reference(Grid g, Grid crop, const std::vector<float> &image,
               std::vector<Complex> &spectrum, std::vector<double> &inverse) {
    using namespace pocketfft;
    std::vector<double> real(g.pixels);
    std::vector<Complex> full(g.half);
    centre(g, image, real);
    r2c<double>({size_t(g.y), size_t(g.x)}, {8L*g.x, 8}, {16L*g.stride, 16},
                shape_t{0,1}, true, real.data(), full.data(), 1.0/g.pixels, 1);
    for (int k = -crop.y/2; k < crop.y/2; ++k) {
        auto from = full.begin() + (k < 0 ? k+g.y : k)*g.stride;
        auto to = spectrum.begin() + (k < 0 ? k+crop.y : k)*crop.stride;
        std::copy_n(from, crop.stride, to);
    }
    c2r<double>({size_t(crop.y), size_t(crop.x)}, {16L*crop.stride, 16}, {8L*crop.x, 8},
                shape_t{0,1}, false, spectrum.data(), real.data(), 1.0, 1);
    centre(crop, real, inverse);
}

template<class T>
void read_frame(std::ifstream &file, std::vector<T> &data) {
    if (!file.read(reinterpret_cast<char *>(data.data()), data.size()*sizeof(T)))
        throw std::runtime_error("missing or partial frame");
}

template<class A, class B>
double error(const std::vector<A> &candidate, const std::vector<B> &truth) {
    double squared = 0, power = 0, peak = 0;
    for (size_t i = 0; i < truth.size(); ++i) {
        double diff = std::abs(Complex(candidate[i]) - Complex(truth[i]));
        squared += diff*diff;
        peak = std::max(peak, diff);
        power += std::norm(Complex(truth[i]));
    }
    if (!std::isfinite(squared) || !std::isfinite(power)) throw std::runtime_error("nonfinite transform");
    double rel = power ? std::sqrt(squared/power) : (peak ? INFINITY : 0.);
    std::cout << ',' << peak << ',' << rel;
    return rel;
}

bool run(Grid g, Grid crop, char **args, bool compare) {
    if (crop.x > g.x || crop.y > g.y) throw std::runtime_error("crop exceeds input");
    std::ifstream frames(args[5], std::ios::binary);
    std::ifstream spectra, planes;
    if (compare) {
        spectra.open(args[6], std::ios::binary);
        planes.open(args[7], std::ios::binary);
        if (!spectra || !planes) throw std::runtime_error("cannot open candidates");
    }
    if (!frames || frames.peek() == EOF) throw std::runtime_error("cannot read input");
    std::vector<float> image(g.pixels), centred(g.pixels), out(crop.pixels), inverse(crop.pixels);
    std::vector<Single> full(g.half), clipped(crop.half), work(crop.half);
    std::vector<Complex> expected(crop.half);
    std::vector<double> real(crop.pixels);
    Plan fwd(fftwf_plan_dft_r2c_2d(g.y, g.x, centred.data(),
             reinterpret_cast<fftwf_complex *>(full.data()), FFTW_ESTIMATE), fftwf_destroy_plan);
    Plan inv(fftwf_plan_dft_c2r_2d(crop.y, crop.x, reinterpret_cast<fftwf_complex *>(work.data()),
             out.data(), FFTW_ESTIMATE), fftwf_destroy_plan);
    if (!fwd || !inv) throw std::runtime_error("FFTW planning failed");
    const double limit = 1.e-5*std::log2(double(g.pixels));
    bool passed = true;
    std::cout << std::setprecision(10) << "frame,forward_ms,crop_ms,inverse_ms,fft_max,fft_rel,image_max,image_rel";
    if (compare) std::cout << ",candidate_fft_max,candidate_fft_rel,candidate_image_max,candidate_image_rel";
    std::cout << ",passed\n";
    for (size_t frame = 1; frames.peek() != EOF; ++frame) {
        read_frame(frames, image);
        auto start = Clock::now();
        centre(g, image, centred);
        fftwf_execute(fwd.get());
        auto forward = Clock::now();
        // Keep the saved spectrum intact across FFTW's destructive inverse.
        for (int j = 0; j < crop.y; ++j) {
            int row = j < crop.y/2 ? j : j + (g.y-crop.y);
            for (int i = 0; i < crop.stride; ++i)
                clipped[j*crop.stride+i] = full[row*g.stride+i] / float(g.pixels);
        }
        std::copy(clipped.begin(), clipped.end(), work.begin());
        auto packed = Clock::now();
        fftwf_execute(inv.get());
        centre(crop, out, inverse);
        auto finish = Clock::now();
        reference(g, crop, image, expected, real);
        using Ms = std::chrono::duration<double, std::milli>;
        std::cout << frame << ',' << Ms(forward-start).count() << ',' << Ms(packed-forward).count()
                  << ',' << Ms(finish-packed).count();
        bool ok = error(clipped, expected) <= limit;
        ok &= error(inverse, real) <= limit;
        if (compare) {
            read_frame(spectra, clipped);
            read_frame(planes, inverse);
            ok &= error(clipped, expected) <= limit;
            ok &= error(inverse, real) <= limit;
        }
        std::cout << ',' << ok << '\n';
        passed &= ok;
    }
    if (frames.bad() || (compare && (spectra.peek() != EOF || planes.peek() != EOF || spectra.bad() || planes.bad())))
        throw std::runtime_error("extra candidate data or read error");
    return passed;
}
}

int main(int argc, char **argv) {
    try {
        if (argc != 6 && argc != 8)
            throw std::runtime_error("usage: preprocess_fft X Y W H frames.f32 [candidate.c64 candidate.f32]");
        return run({dimension(argv[1]), dimension(argv[2])}, {dimension(argv[3]), dimension(argv[4])},
                   argv, argc == 8) ? 0 : 1;
    } catch (const std::exception &error) {
        std::cerr << error.what() << '\n';
        return 2;
    }
}
