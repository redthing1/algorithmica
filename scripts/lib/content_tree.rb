# frozen_string_literal: true

require 'yaml'
require 'pathname'
require 'date'

module BookContent
  FrontMatter = Struct.new(:meta, :body, keyword_init: true)
  Entry = Struct.new(:path, :meta, :body, :kind, :depth, keyword_init: true)

  PERMITTED_CLASSES = [Date, Time].freeze

  module_function

  def parse_markdown(path)
    text = path.read
    if text =~ /\A---\s*\n(.*?)\n---\s*\n?/m
      fm_raw = Regexp.last_match(1)
      body = text[Regexp.last_match.end(0)..] || ''
      meta = YAML.safe_load(fm_raw, permitted_classes: PERMITTED_CLASSES, aliases: true) || {}
      FrontMatter.new(meta: meta, body: body)
    else
      FrontMatter.new(meta: {}, body: text)
    end
  end

  def collect_entries(root_dir, include_drafts: false, depth: 1)
    entries = []

    index_path = root_dir.join('_index.md')
    if index_path.exist?
      data = parse_markdown(index_path)
      meta = data.meta
      unless meta['draft'] && !include_drafts
        entries << Entry.new(path: index_path, meta: meta, body: data.body, kind: :index, depth: depth)
      end
    end

    page_entries = []
    child_sections = []

    root_dir.each_child do |child|
      next if child.basename.to_s.start_with?('.')

      if child.directory?
        section_index = child.join('_index.md')
        section_meta = section_index.exist? ? parse_markdown(section_index).meta : {}
        next if section_meta['draft'] && !include_drafts
        weight = section_meta['weight'] || 0
        child_sections << [weight, child.basename.to_s, child]
      elsif child.file? && child.extname == '.md' && child.basename.to_s != '_index.md'
        data = parse_markdown(child)
        next if data.meta['draft'] && !include_drafts
        page_entries << Entry.new(path: child, meta: data.meta, body: data.body, kind: :page, depth: depth)
      end
    end

    page_entries.sort_by! do |entry|
      weight = entry.meta['weight'] || 0
      title = entry.meta['title'] || entry.path.basename(sub_ext: '.md').to_s
      [weight, title]
    end
    entries.concat(page_entries)

    child_sections.sort_by! { |weight, name, _| [weight, name] }
    child_sections.each do |_, _, child|
      entries.concat collect_entries(child, include_drafts: include_drafts, depth: depth + 1)
    end

    entries
  end

  def route_for(path, root_dir)
    relative = path.relative_path_from(root_dir)
    if path.basename.to_s == '_index.md'
      dir = relative.dirname
      dir = Pathname.new('') if dir.to_s == '.'
      dir
    else
      relative.sub_ext('')
    end
  end
end
