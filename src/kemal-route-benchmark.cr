#!/usr/bin/env crystal

# RouteHandler lookup micro-benchmark
#
# Compatible with old and new versions of Kemal (LRU/Hash).
# Measures lookup throughput under configurable path diversity.
#
# Usage examples:
#   crystal run bench/route_handler_bench.cr -- --unique 10000 --lookups 200000
#   crystal build --release bench/route_handler_bench.cr && ./route_handler_bench --unique 50000 --lookups 1000000
#
# Options:
#   --unique N       Number of unique GET paths to register (default: 10000)
#   --lookups N      Number of lookup operations to run (default: 200000)
#   --head P         Percentage [0-100] of lookups using HEAD (fallback to GET) (default: 0)
#   --seed N         RNG seed (default: 42)
#   --paths-perf N   Print every N ops (0 to disable) (default: 0)

require "option_parser"
require "time"
require "random"
require "kemal"

struct Workload
  getter unique_paths : Int32
  getter total_lookups : Int32
  getter head_percent : Int32
  getter seed : Int32
  getter progress_every : Int32

  def initialize(@unique_paths : Int32, @total_lookups : Int32, @head_percent : Int32, @seed : Int32, @progress_every : Int32)
  end
end

module Bench
  extend self

  def build_routes(unique_paths : Int32)
    # Build unique GET routes like /bench/N
    0.upto(unique_paths - 1) do |i|
      get "/bench/#{i}" do
        "ok"
      end
    end
  end

  def run_lookups(work : Workload)
    rng = Random::PCG32.new(work.seed.to_u64)
    idx_range = work.unique_paths

    # Warmup: fill cache reasonably
    warmup_iters = Math.min(work.total_lookups // 10, 50_000)
    warmup_iters.times do
      i = rng.rand(idx_range)
      Kemal::RouteHandler::INSTANCE.lookup_route("GET", "/bench/#{i}")
    end

    # Timed
    start = Time.monotonic
    head_threshold = work.head_percent * 100 # compare against 0..9999
    1.upto(work.total_lookups) do |iter|
      i = rng.rand(idx_range)
      if head_threshold > 0 && rng.rand(10_000) < head_threshold
        Kemal::RouteHandler::INSTANCE.lookup_route("HEAD", "/bench/#{i}")
      else
        Kemal::RouteHandler::INSTANCE.lookup_route("GET", "/bench/#{i}")
      end
      if work.progress_every > 0 && (iter % work.progress_every == 0)
        # Print lightweight progress marker
        print "."
      end
    end
    elapsed = Time.monotonic - start
    {elapsed, (work.total_lookups.to_f64 / elapsed.total_seconds)}
  end

  def print_header(work : Workload)
    puts "Kemal RouteHandler Lookup Benchmark"
    puts "Crystal #{Crystal::VERSION} | Kemal #{Kemal::VERSION}"
    puts "unique_paths=#{work.unique_paths} lookups=#{work.total_lookups} head_percent=#{work.head_percent}% seed=#{work.seed}"
  end
end

# CLI parse
unique_paths = 10_000
total_lookups = 200_000
head_percent = 0
seed = 42
progress_every = 0

OptionParser.parse do |parser|
  parser.banner = "Usage: route_handler_bench [options]"
  parser.on("--unique N", "Number of unique GET paths") { |v| unique_paths = v.to_i }
  parser.on("--lookups N", "Number of lookup operations") { |v| total_lookups = v.to_i }
  parser.on("--head P", "HEAD lookups percentage [0-100]") { |v| head_percent = v.to_i }
  parser.on("--seed N", "RNG seed") { |v| seed = v.to_i }
  parser.on("--paths-perf N", "Print progress every N ops (0=off)") { |v| progress_every = v.to_i }
  parser.on("-h", "--help", "Show help") { puts parser; exit 0 }
end

work = Workload.new(unique_paths, total_lookups, head_percent, seed, progress_every)
Bench.print_header(work)

# Avoid starting server; just prepare routes
Bench.build_routes(work.unique_paths)

elapsed, throughput = Bench.run_lookups(work)

puts "\nElapsed: #{elapsed.total_milliseconds.round(2)} ms"
puts "Throughput: #{throughput.round(2)} lookups/sec"
