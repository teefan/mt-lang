#!/usr/bin/env ruby
# frozen_string_literal: true
#
# strict_types_census — run `mtc check --strict-types` over the standard
# library, examples, and the self-host sources, and print how often each
# implicit assignability pair is accepted.
#
# This is the Stage 0 observation tool for B3: no file is changed and warnings
# do not fail the run.  Compare the output before/after adding explicit
# coercion rules, and use it to choose the next safe tightening.
#
# Usage:
#   tools/strict_types_census.rb [options]
#
# Options:
#   --self PATH          compiler binary          (default: build/stage2/mtc)
#   --targets LIST       comma-separated paths    (default: std,examples,projects/mtc/src)
#   --fail-on-warning    exit 1 when any strict warning remains
#   --jobs N             parallel check processes (default 4, capped at 4)
#   -q, --quiet          print only the pair table
#   -h, --help           show this message
#
# Warning lines look like:
#   warning[strict-types]: strict assignability: implicit Box[int] -> Box[str] -- path:9:17

require "open3"
require "tmpdir"

ROOT = File.expand_path("..", __dir__)
self_bin = File.join(ROOT, "build/stage2/mtc")
targets = %w[std examples projects/mtc/src]
quiet = false
fail_on_warning = false
jobs = 4

argv = ARGV.dup
until argv.empty?
  arg = argv.shift
  case arg
  when "--self"
    self_bin = argv.shift
  when "--targets"
    targets = argv.shift.to_s.split(",").reject(&:empty?)
  when "-q", "--quiet"
    quiet = true
  when "--fail-on-warning"
    fail_on_warning = true
  when "--jobs"
    jobs = argv.shift.to_i
  when "-h", "--help"
    puts File.read(__FILE__).lines[2..].join.gsub(/^# ?/, "")
    exit 0
  else
    warn "error: unknown argument #{arg}"
    exit 2
  end
end

self_bin = File.expand_path(self_bin, ROOT)
unless File.executable?(self_bin)
  warn "error: compiler not executable: #{self_bin}"
  exit 2
end
if targets.empty?
  warn "error: no targets"
  exit 2
end
jobs = 1 if jobs < 1
jobs = 4 if jobs > 4

# `check` analyzes every operand as its own root, so a directory target is a
# list of independent files.  Split that list into contiguous shards and run up
# to `jobs` compiler processes; warnings are deduplicated below, so shard order
# cannot change the counts.
def target_files(path)
  return [path] unless File.directory?(path)

  Dir.glob(File.join(path, "**", "*.mt")).sort
end

def run_check(binary, files, root)
  out, err, status = Open3.capture3(
    binary, "check", "--strict-types", *files, "-I", root, chdir: root
  )
  [out + err, status.exitstatus]
end

def check_target(binary, path, root, jobs)
  files = target_files(path)
  return ["", 0] if files.empty?
  return run_check(binary, files, root) if jobs <= 1 || files.length == 1

  shard_size = (files.length + jobs - 1) / jobs
  text = +""
  exit_status = 0
  Dir.mktmpdir("mtc-strict-census-") do |dir|
    handles = files.each_slice(shard_size).each_with_index.map do |shard, index|
      out_path = File.join(dir, "out-#{index}")
      err_path = File.join(dir, "err-#{index}")
      pid = Process.spawn(
        binary, "check", "--strict-types", *shard, "-I", root,
        chdir: root, out: out_path, err: err_path
      )
      [pid, out_path, err_path]
    end
    handles.each do |pid, out_path, err_path|
      _pid, status = Process.wait2(pid)
      exit_status = status.exitstatus if exit_status.zero? && !status.success?
      text << File.binread(out_path).force_encoding(Encoding::UTF_8)
      text << File.binread(err_path).force_encoding(Encoding::UTF_8)
    end
  end
  [text, exit_status]
end

counts = Hash.new(0)
per_target = Hash.new { |h, k| h[k] = Hash.new(0) }
seen = {}

targets.each do |target|
  path = File.expand_path(target, ROOT)
  unless File.exist?(path)
    warn "error: target not found: #{target}"
    status = 2
    next
  end
  unless quiet
    puts "scanning #{target}"
  end
  text, exit_status = check_target(self_bin, path, ROOT, jobs)
  text.each_line do |line|
    unless line.start_with?("warning[strict-types]: ")
      next
    end
    normalized = line.chomp
    next if seen[normalized]
    seen[normalized] = true
    message = normalized.sub("warning[strict-types]: ", "").sub(/ -- .*\z/, "")
    counts[message] += 1
    per_target[target][message] += 1
  end
  # `check` exits nonzero when the corpus has semantic errors.  The census is
  # an observation, not a gate, so keep the warnings it did produce.
  unless exit_status.zero? || quiet
    puts "  #{target}: check exited #{exit_status}"
  end
end

total = counts.values.sum
puts
puts "strict-types census: #{total} unique warning(s), #{counts.length} distinct pair(s)"
per_target.each do |target, pairs|
  puts "  #{target}: #{pairs.values.sum} warning(s)"
end
puts
counts.sort_by { |message, count| [-count, message] }.each do |message, count|
  puts "#{count}\t#{message}"
end

exit(fail_on_warning && total > 0 ? 1 : 0)
