#!/usr/bin/env ruby
# frozen_string_literal: true

require 'pathname'
require_relative 'lib/content_tree'

ROOT = Pathname.new(__dir__).join('..').expand_path
CONTENT_ROOT = ROOT.join('content', 'english', 'hpc')

entries = BookContent.collect_entries(CONTENT_ROOT)

entries.each do |entry|
  weight = entry.meta['weight'] || 0
  title = entry.meta['title'] || entry.path.basename(sub_ext: '.md').to_s
  puts [entry.depth, weight, entry.kind, entry.path.relative_path_from(ROOT), title].join(' | ')
end
