# frozen_string_literal: true

require "json"

path = File.expand_path("../coverage/.resultset.json", __dir__)
abort "coverage result missing at #{path}" unless File.exist?(path)

named = %w[
  pool_assessment.rb
  token_assessment.rb
  observation_validator.rb
  observation_recorder.rb
  risk_calculator.rb
].freeze

def hit_count(entry)
  case entry
  when nil then nil
  when Numeric then entry.to_i
  when Array then hit_count(entry.first)
  when Hash then hit_count(entry["hits"] || entry[:hits])
  else
    nil
  end
end

result = JSON.parse(File.read(path))
coverage = result.values.first.fetch("coverage")
rows = named.map do |name|
  file, lines = coverage.find { |candidate, _| candidate.end_with?("/#{name}") || candidate.end_with?("\\#{name}") }
  abort "coverage missing for #{name}" unless file
  line_entries = lines.is_a?(Hash) ? lines["lines"] : lines

  executable = line_entries.filter_map { |entry| hit_count(entry) }
  covered = executable.count(&:positive?)
  total = executable.length
  percent = total.zero? ? 0 : (100.0 * covered / total)
  { file: name, covered: covered, total: total, percent: percent.round(2) }
end

covered = rows.sum { |row| row[:covered] }
total = rows.sum { |row| row[:total] }
percent = total.zero? ? 0 : (100.0 * covered / total)
puts JSON.pretty_generate(files: rows, covered: covered, total: total, percent: percent.round(2))
abort "freshness/risk line coverage #{percent.round(2)}% is below 85% (#{covered}/#{total})" if percent < 85
