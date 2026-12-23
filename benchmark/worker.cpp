// Synthetic one-step decoder benchmark. Each process owns only its local
// layers. The first stage also owns both uses of the tied token matrix and the
// loss.
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <mlx/mlx.h>
#include <stdexcept>
#include <vector>
using namespace mlx::core;
using Args = std::vector<array>;
constexpr int T = 1024, D = 1024, H = 2688, V = 16384, L = 20;
constexpr float scale = 256;
constexpr size_t block = T * D * 2;
static void check(bool ok) {
  if (!ok)
    throw std::runtime_error("Invalid pipeline data");
}
static void event(char kind, const void *data = nullptr, size_t count = 0) {
  check(putchar(kind) != EOF);
  if (count)
    check(fwrite(data, 1, count, stdout) == count);
  check(fflush(stdout) == 0);
}
static void sendTensor(char kind, array x) {
  auto a = contiguous(astype(x, float16));
  eval(a);
  check(a.nbytes() == block);
  event(kind, a.data<float16_t>(), block);
}
static array receive(char kind) {
  check(getchar() == kind);
  std::vector<float16_t> data(T * D);
  check(fread(data.data(), 1, block, stdin) == block);
  return array(data.begin(), {T, D}, float16);
}
static array norm(const array &x, const array &w) {
  return fast::rms_norm(x, w, 1e-5f);
}
static array layer(array x, const Args &p, size_t j) {
  auto qkv = split(matmul(norm(x, p[j]), p[j + 1]), Shape{D, D + 256}, 1);
  auto heads = [](array y) {
    return transpose(reshape(y, {1, T, -1, 64}), {0, 2, 1, 3});
  };
  auto rope = [&](array y) {
    return fast::rope(heads(y), 64, false, 100000.f, 1.f, 0);
  };
  auto a = fast::scaled_dot_product_attention(
      rope(qkv[0]), rope(qkv[1]), heads(qkv[2]), 0.125f, -1, "causal");
  x = x + matmul(reshape(transpose(a, {0, 2, 1, 3}), {T, D}), p[j + 2]);
  auto uv = split(matmul(norm(x, p[j + 3]), p[j + 4]), 2, 1);
  return x + matmul(uv[0] * (uv[1] * sigmoid(uv[1])), p[j + 5]);
}
struct Stage {
  int start, end;
  Args weights, grads;
  Stage(int first, int last) : start(first), end(last) {
    for (int i = first; i < last; i++) {
      random::seed(2407 + i);
      auto matrix = [](int a, int b, bool residual = false) {
        return random::normal({a, b}, float16, 0.f, residual ? 0.003f : 0.02f);
      };
      for (auto w :
           {ones({D}, float16), matrix(D, D + 512), matrix(D, D, true),
            ones({D}, float16), matrix(D, 2 * H), matrix(H, D, true)}) {
        weights.push_back(w);
        eval(w);
      }
    }
    if (!first) {
      random::seed(123);
      weights.push_back(random::normal({V, D}, float16, 0.f, 0.02f));
      weights.push_back(ones({D}, float16));
      eval(weights);
    }
  }
  size_t embedding() const { return (end - start) * 6; }
  void add(size_t j, array x) {
    auto g = astype(x, float32);
    if (grads.empty())
      grads.assign(weights.size(), array(0.f));
    grads[j] = grads[j] + g;
  }
  array forward(array x) {
    for (size_t j = 0; j < embedding(); j += 6)
      x = layer(x, weights, j);
    eval(x);
    return x;
  }
  // Recompute in small groups to bound activation storage on 8 GB Macs.
  array backward(array x, array dy) {
    constexpr size_t group = 3 * 6;
    Args inputs{x};
    for (size_t j = 0; j + group < embedding(); j += group) {
      for (size_t k = j; k < j + group; k += 6)
        x = layer(x, weights, k);
      eval(x);
      inputs.push_back(x);
    }
    for (int i = int(inputs.size()) - 1; i >= 0; --i) {
      size_t j = i * group, stop = std::min(j + group, embedding());
      Args args{inputs[i]};
      args.insert(args.end(), weights.begin() + j, weights.begin() + stop);
      auto result = vjp(
          [](const Args &a) {
            auto z = a[0];
            for (size_t k = 1; k < a.size(); k += 6)
              z = layer(z, a, k);
            return Args{z};
          },
          args, Args{dy});
      dy = result.second[0];
      for (size_t k = j; k < stop; k++)
        add(k, result.second[1 + k - j]);
      eval(grads);
      eval(dy);
    }
    return dy;
  }
  array head(array x, array target, double &loss) {
    auto e = embedding();
    auto res = vjp(
        [&](const Args &a) {
          auto logits = matmul(norm(a[0], a[2]), transpose(a[1]));
          auto ce = fast::cross_entropy(logits, target);
          return Args{mean(astype(ce, float32))};
        },
        Args{x, weights[e], weights[e + 1]}, Args{array(scale)});
    add(e, res.second[1]);
    add(e + 1, res.second[2]);
    eval(grads);
    eval(res.second[0]);
    loss += res.first[0].item<float>();
    return res.second[0];
  }
  void embedGrad(array ids, array dy) {
    auto e = embedding();
    auto r =
        vjp([&](const array &a) { return take(a, ids, 0); }, weights[e], dy);
    add(e, r.second);
    eval(grads[e]);
  }
  float norm2(int n) {
    auto total = array(0.f);
    for (auto &g : grads)
      total = total + sum(square(g / (scale * n)));
    return total.item<float>();
  }
  void update(int n, float squared) {
    check(std::isfinite(squared) && squared > 0);
    float mult = 1.f / (scale * n * std::max(1.f, std::sqrt(squared)));
    // First AdamW step, zero initial state. Keep both moments until the end.
    Args state;
    for (size_t i = 0; i < weights.size(); i++) {
      auto g = grads[i] * mult;
      auto m = g * 0.1f, v = square(g) * 0.05f;
      auto w = astype(weights[i], float32);
      auto next = astype(w * (weights[i].ndim() == 2 ? 0.99997f : 1.f) -
                             0.0003f * (m / 0.1f) / (sqrt(v / 0.05f) + 1e-8f),
                         float16);
      eval(next, m, v);
      state.push_back(m);
      state.push_back(v);
      weights[i] = next;
      grads[i] = array(0.f);
    }
    grads.clear();
  }
};
static array tokens(int n, bool target = false) {
  std::vector<int> ids(T);
  for (int j = 0; j < T; j++) {
    uint32_t v = uint32_t(n * (T + 1) + j + int(target) + 2407);
    v = (v ^ (v >> 16)) * 0x7feb352du;
    v = (v ^ (v >> 15)) * 0x846ca68bu;
    ids[j] = (v ^ (v >> 16)) % V;
  }
  return array(ids.begin(), {T}, int32);
}
int main(int argc, char **argv) try {
  check(argc == 4);
  int size = atoi(argv[1]), rank = atoi(argv[2]), n = atoi(argv[3]);
  check((size >= 1 && size <= 3) && rank >= 0 && rank < size &&
        (n == 8 || n == 32 || n == 2));
  set_cache_limit(128 * 1024 * 1024);
  int boundaries[] = {0, 6, 13, L};
  if (size == 2) {
    boundaries[1] = 9;
    boundaries[2] = L;
  }
  Stage s(boundaries[rank], size == 1 ? L : boundaries[rank + 1]);
  // Warm up forward, gradient and loss kernels before the timed barrier.
  {
    double loss = 0;
    auto ids = tokens(99);
    auto x =
        rank ? ones({T, D}, float16) : take(s.weights[s.embedding()], ids, 0);
    auto y = s.forward(x);
    auto dy = rank ? ones({T, D}, float16) * 0.001f
                   : s.head(y, tokens(99, true), loss);
    auto grad = s.backward(x, dy);
    if (!rank)
      s.embedGrad(ids, grad);
    eval(s.grads);
    s.grads.clear();
  }
  event('R');
  check(getchar() == 'G');
  double loss = 0;
  if (size == 1) {
    for (int i = 0; i < n; i++) {
      auto ids = tokens(i);
      auto x = take(s.weights[s.embedding()], ids, 0);
      auto dy = s.head(s.forward(x), tokens(i, true), loss);
      s.embedGrad(ids, s.backward(x, dy));
      event('P');
    }
  } else {
    Args inputs, outputs;
    for (int i = 0; i < n; i++) {
      auto x =
          rank ? receive('F') : take(s.weights[s.embedding()], tokens(i), 0);
      inputs.push_back(x);
      sendTensor('F', s.forward(x));
      event('P');
    }
    if (!rank) {
      for (int i = 0; i < n; i++)
        outputs.push_back(receive('F'));
      for (int i = 0; i < n + 3; i++) {
        if (i < n)
          sendTensor('B', s.head(outputs[i], tokens(i, true), loss));
        if (i >= 3) {
          s.embedGrad(tokens(i - 3), s.backward(inputs[i - 3], receive('B')));
          event('P');
        }
      }
    } else {
      for (int i = 0; i < n; i++) {
        sendTensor('B', s.backward(inputs[i], receive('B')));
        event('P');
      }
    }
  }
  float sq = s.norm2(n);
  check(std::isfinite(sq) && sq > 0);
  event('N', &sq, sizeof(sq));
  check(getchar() == 'U' && fread(&sq, 1, sizeof(sq), stdin) == sizeof(sq));
  s.update(n, sq);
  float value = loss / n;
  check(std::isfinite(value));
  event('D', &value, sizeof(value));
  return 0;
} catch (const std::exception &e) {
  fprintf(stderr, "%s\n", e.what());
  return 1;
}
