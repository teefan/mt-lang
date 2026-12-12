#!/usr/bin/env ruby
# frozen_string_literal: true

# Smoke for `mtc docs`: start the server (ephemeral port), fetch the
# reference/module/source/highlight/search/static/404 routes, check the
# byte-stable responses, then SIGTERM and require exit 0.
#
#   ruby tools/docs_smoke.rb [--self PATH] [--verbose]

require "fileutils"
require "json"
require "net/http"
require "open3"
require "timeout"
require "uri"

ROOT = File.expand_path("..", __dir__)
SELF = File.expand_path(ENV.fetch("SELF", File.join(ROOT, "build/stage2/mtc")), ROOT)

class SmokeFailure < StandardError; end

def verbose?
  ARGV.include?("--verbose")
end

def self_path
  index = ARGV.index("--self")
  index ? File.expand_path(ARGV[index + 1], ROOT) : SELF
end

def log(message)
  puts message if verbose?
end

def check(condition, message)
  raise SmokeFailure, message unless condition
end

def content_type(response)
  response["content-type"].to_s.gsub(/\s+/, "").downcase
end

# Start a docs server; return [pid, wait_thr, stdout, stderr, url].
def start_server(command)
  env = { "BROWSER" => "true" }
  stdin, stdout, stderr, wait_thr = Open3.popen3(env, *command, chdir: ROOT)
  stdin.close

  out = +""
  err = +""
  queue = Queue.new
  out_thread = Thread.new do
    stdout.each_line { |line| out << line; queue << line }
  rescue IOError
  end
  err_thread = Thread.new do
    stderr.each_line { |line| err << line }
  rescue IOError
  end

  url = nil
  Timeout.timeout(60) do
    loop do
      line = queue.pop
      if (match = line.match(%r{Serving Milk Tea docs at (http://127\.0\.0\.1:\d+/)}))
        url = match[1]
        break
      end
      raise SmokeFailure, "docs server exited before its banner:\n#{err}" if !wait_thr.alive? && queue.empty?
    end
  end

  [wait_thr.pid, wait_thr, out, err, out_thread, err_thread, url]
end

def get(url)
  uri = URI(url)
  Net::HTTP.start(uri.host, uri.port, read_timeout: 30, open_timeout: 10) do |http|
    http.request(Net::HTTP::Get.new(uri))
  end
end

def stop(pid, wait_thr, out_thread, err_thread)
  # Ctrl+C (SIGINT) is the host's documented shutdown path; Puma turns TERM
  # into a signal termination with no exit status.
  Process.kill("INT", pid)
  status = Timeout.timeout(15) { wait_thr.value }
  out_thread.join(1)
  err_thread.join(1)
  status
end

def exercise(command, label)
  pid, wait_thr, out, err, out_thread, err_thread, base = start_server(command)
  log("#{label}: #{base}")

  root = get(base)
  check(root.code == "200", "#{label}: / status #{root.code}")
  check(content_type(root).start_with?("text/html"), "#{label}: / content-type #{root["content-type"].inspect}")
  check(root.body.include?("Milk Tea"), "#{label}: / is not the reference index")

  reference = get("#{base}reference/")
  check(reference.code == "200" && reference.body == root.body, "#{label}: /reference/ mismatch")

  redirect = get("#{base}reference")
  check(redirect.code == "302", "#{label}: /reference status #{redirect.code}")
  check(redirect["location"].to_s.end_with?("/reference/"), "#{label}: /reference location #{redirect["location"].inspect}")

  stdlib = get("#{base}stdlib")
  check(stdlib.code == "200", "#{label}: /stdlib status #{stdlib.code}")
  %w[vec string map].each do |name|
    check(stdlib.body.include?(name), "#{label}: /stdlib is missing #{name}")
  end

  module_page = get("#{base}stdlib/vec")
  check(module_page.code == "200", "#{label}: /stdlib/vec status #{module_page.code}")
  check(module_page.body.include?("Vec"), "#{label}: /stdlib/vec is missing Vec")

  source = get("#{base}stdlib/vec/source/vec")
  check(source.code == "200", "#{label}: source status #{source.code}")
  check(content_type(source).start_with?("text/plain"), "#{label}: source content-type #{source["content-type"].inspect}")
  check(source.body.include?("public struct Vec"), "#{label}: source body mismatch")

  highlight = get("#{base}stdlib/vec/source/vec/hl")
  check(["200", "503"].include?(highlight.code), "#{label}: highlight status #{highlight.code}")
  if highlight.code == "200"
    check(content_type(highlight).start_with?("text/html"), "#{label}: highlight content-type #{highlight["content-type"].inspect}")
    check(highlight.body.include?("Milk Tea Snapshot"), "#{label}: highlight body mismatch")
  end

  search = get("#{base}api/search?q=ve")
  check(search.code == "200", "#{label}: search status #{search.code}")
  check(content_type(search).start_with?("application/json"), "#{label}: search content-type #{search["content-type"].inspect}")
  entries = JSON.parse(search.body)
  entry = entries.find { |item| item["name"] == "vec" }
  check(entry, "#{label}: search is missing vec")
  check(entry["kind"] == "file", "#{label}: search vec kind #{entry["kind"].inspect}")

  css = get("#{base}css/docs.css")
  check(css.code == "200" && content_type(css).start_with?("text/css"), "#{label}: css route")
  js = get("#{base}js/docs.js")
  check(js.code == "200" && content_type(js).start_with?("text/javascript"), "#{label}: js route")

  missing = get("#{base}nope")
  check(missing.code == "404", "#{label}: missing status #{missing.code}")

  status = stop(pid, wait_thr, out_thread, err_thread)
  check(status.exitstatus == 0, "#{label}: exit #{status.exitstatus.inspect}, stderr=#{err.inspect}")
  normalized = out.gsub(%r{http://127\.0\.0\.1:\d+/}, "<URL>/")
  # Sinatra/Puma appends its own startup/shutdown log lines to stdout; the
  # CLI's banner is the stable prefix.
  check(normalized.start_with?("Serving Milk Tea docs at <URL>/\nPress Ctrl+C to stop.\n"),
        "#{label}: unexpected stdout #{normalized.inspect}")

  { root: root.body, reference: reference.body, source: source.body, css: css.body, js: js.body,
    highlight: highlight.code == "200" ? highlight.body : nil }
rescue StandardError
  begin
    Process.kill("KILL", pid) if pid && wait_thr&.alive?
  rescue StandardError
    nil
  end
  raise
end

# Exercise the terminal retrieval modes before starting the server: they are
# the agent-facing surface and must not require HTTP.
def cli(self_bin, *args)
  out, err, status = Open3.capture3(self_bin, *args, chdir: ROOT)
  [out, err, status.exitstatus]
end

def exercise_cli(self_bin)
  manual = File.read(File.join(ROOT, "docs/language-manual.md"))

  out, err, status = cli(self_bin, "docs", "--all")
  check(status == 0, "docs --all: exit #{status}, stderr=#{err.inspect}")
  check(out == manual, "docs --all: output differs from docs/language-manual.md")

  out, err, status = cli(self_bin, "docs", "--list")
  check(status == 0, "docs --list: exit #{status}, stderr=#{err.inspect}")
  check(out.include?("Source Files And Modules"), "docs --list: missing a top-level topic")
  check(out.include?("match"), "docs --list: missing the match topic")

  version_out, = cli(self_bin, "version")
  expected_version = version_out.strip.sub(/\Amtc /, "")

  out, err, status = cli(self_bin, "docs", "--list", "--json")
  check(status == 0, "docs --list --json: exit #{status}, stderr=#{err.inspect}")
  index = JSON.parse(out)
  check(index["version"] == expected_version, "docs --list --json: version mismatch")
  check(index["topics"].any? { |topic| topic["slug"] == "match" }, "docs --list --json: missing match")

  out, err, status = cli(self_bin, "docs", "--print", "match")
  check(status == 0, "docs --print match: exit #{status}, stderr=#{err.inspect}")
  check(out.start_with?("### 4.2 Match"), "docs --print match: wrong section start")
  check(!out.include?("<!DOCTYPE"), "docs --print match: HTML leaked into Markdown")
  out_number, = cli(self_bin, "docs", "--print", "4.2")
  check(out_number == out, "docs --print 4.2 differs from the slug form")

  _, err, status = cli(self_bin, "docs", "--print", "no-such-topic")
  check(status == 1, "docs --print unknown: exit #{status}")
  check(err.include?("unknown topic"), "docs --print unknown: missing diagnostic")

  out, err, status = cli(self_bin, "docs", "--search", "atomic")
  check(status == 0, "docs --search atomic: exit #{status}, stderr=#{err.inspect}")
  check(out.include?("Type constructors"), "docs --search atomic: missing topic")
  check(out.include?("atomic[T]"), "docs --search atomic: missing snippet")

  out, err, status = cli(self_bin, "docs", "--search", "atomic", "--json")
  check(status == 0, "docs --search --json: exit #{status}, stderr=#{err.inspect}")
  search = JSON.parse(out)
  check(search["query"] == "atomic", "docs --search --json: wrong query")
  check(search["results"].any? { |row| row["slug"] == "type-constructors" },
        "docs --search --json: missing type-constructors")

  out, err, status = cli(self_bin, "docs", "--search", "no-such-term")
  check(status == 0, "docs --search no match: exit #{status}, stderr=#{err.inspect}")
  check(out.include?("No topics match"), "docs --search no match: missing diagnostic")

  out, err, status = cli(self_bin, "std", "doc", "vec", "push")
  check(status == 0, "std doc vec push: exit #{status}, stderr=#{err.inspect}")
  check(out.include?("Vec.push"), "std doc vec push: missing declaration")
  check(out.include?("public editable function push"), "std doc vec push: missing signature")
  check(!out.include?("missing storage"), "std doc vec push: function body leaked")

  out, err, status = cli(self_bin, "std", "doc", "vec", "with_capacity_exact")
  check(status == 0, "std doc vec with_capacity_exact: exit #{status}, stderr=#{err.inspect}")
  check(out.include?("allocates exactly"), "std doc: doc comment missing")

  out, err, status = cli(self_bin, "std", "doc", "vec", "--json")
  check(status == 0, "std doc vec --json: exit #{status}, stderr=#{err.inspect}")
  doc = JSON.parse(out)
  check(doc["module"] == "vec", "std doc --json: wrong module")
  check(doc["declarations"].any? { |decl| decl["name"] == "Vec.push" }, "std doc --json: missing Vec.push")

  _, err, status = cli(self_bin, "std", "doc", "vec", "no-such-symbol")
  check(status == 1, "std doc unknown symbol: exit #{status}")
  check(err.include?("not found"), "std doc unknown symbol: missing diagnostic")

  out, err, status = cli(self_bin, "std", "search", "push")
  check(status == 0, "std search push: exit #{status}, stderr=#{err.inspect}")
  check(out.include?("Vec.push"), "std search push: missing Vec.push")

  out, err, status = cli(self_bin, "std", "search", "push", "--json")
  check(status == 0, "std search --json: exit #{status}, stderr=#{err.inspect}")
  search = JSON.parse(out)
  check(search["query"] == "push", "std search --json: wrong query")
  check(search["modules"].any? { |mod| mod["matches"].any? { |row| row["name"] == "Vec.push" } },
        "std search --json: missing Vec.push")

  out, err, status = cli(self_bin, "std", "search", "no-such-symbol")
  check(status == 0, "std search no match: exit #{status}, stderr=#{err.inspect}")
  check(out.include?("No std modules match"), "std search no match: missing diagnostic")

  out, err, status = cli(self_bin, "examples", "list")
  check(status == 0, "examples list: exit #{status}, stderr=#{err.inspect}")
  check(out.include?("Async"), "examples list: missing Async")

  out, err, status = cli(self_bin, "examples", "list", "--json")
  check(status == 0, "examples list --json: exit #{status}, stderr=#{err.inspect}")
  listing = JSON.parse(out)
  check(listing["sections"].any? { |section| section["slug"] == "async" }, "examples list --json: missing async")

  out, err, status = cli(self_bin, "examples", "show", "16")
  check(status == 0, "examples show 16: exit #{status}, stderr=#{err.inspect}")
  check(out.include?("async function async_child"), "examples show 16: wrong section")
  out_slug, = cli(self_bin, "examples", "show", "async")
  check(out_slug == out, "examples show async differs from the id form")

  _, err, status = cli(self_bin, "examples", "show", "no-such-section")
  check(status == 1, "examples show unknown: exit #{status}")
  check(err.include?("unknown section"), "examples show unknown: missing diagnostic")
end

self_bin = self_path
check(File.file?(self_bin) && File.executable?(self_bin), "compiler not found: #{self_bin}")

exercise_cli(self_bin)
exercise([self_bin, "docs"], "self")

puts "docs smoke: self=ok"
