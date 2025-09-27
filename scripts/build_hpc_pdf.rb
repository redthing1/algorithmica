#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'
require 'pathname'
require_relative 'lib/content_tree'

module HpcPdf
  extend self

  ROOT = Pathname.new(__dir__).join('..').expand_path
  CONTENT_ROOT = ROOT.join('content', 'english', 'hpc')
  STATIC_PATHS = [CONTENT_ROOT, ROOT.join('static'), ROOT.join('themes', 'algorithmica', 'static')].freeze
  BUILD_DIR = ROOT.join('build', 'pdf')
  OUTPUT_DIR = ROOT.join('public', 'pdf')

  IMAGE_PATTERN = /!\[([^\]]*)\]\(([^)]+)\)/.freeze
  FRACTIONS = {
    '⅛' => '1/8',
    '⅓' => '1/3',
    '⅔' => '2/3',
    '⅘' => '4/5',
    '⅚' => '5/6'
  }.freeze
  GEOMETRY = ENV.fetch('PDF_GEOMETRY', 'paperwidth=210mm,paperheight=297mm,margin=22mm').freeze
  CLASSOPTIONS = ENV.fetch('PDF_CLASSOPTIONS', 'oneside').freeze
  MONOFONT = ENV.fetch('PDF_MONOFONT', 'Inconsolata-Regular').freeze
  MONOFONT_OPTS = ENV.fetch('PDF_MONOFONT_OPTS', 'Scale=0.95').freeze
  MONOFONT_EXT = ENV.fetch('PDF_MONOFONT_EXTENSION', 'otf').freeze
  HIGHLIGHT_STYLE = ENV.fetch('PDF_HIGHLIGHT_STYLE', 'pygments').freeze
  CODE_FONT_SIZE = ENV.fetch('PDF_CODE_FONT_SIZE', '\\small').freeze
  CODE_LINE_SPREAD = ENV.fetch('PDF_CODE_LINE_SPREAD', '1.05').freeze
  BOX_DRAWING_MAP = {
    '│' => '|', '┤' => '|', '├' => '|', '┆' => '|', '┇' => '|',
    '─' => '-', '┬' => '-', '┴' => '-', '┄' => '-', '┅' => '-',
    '┼' => '+', '┌' => '+', '┐' => '+', '└' => '+', '┘' => '+',
    '═' => '=', '║' => '||', '╔' => '+', '╗' => '+', '╚' => '+', '╝' => '+',
    '╠' => '+', '╣' => '+', '╦' => '+', '╩' => '+', '╬' => '+',
    '≥' => '>=', '≤' => '<=', '≠' => '!='
  }.freeze
  def run
    FileUtils.mkdir_p(BUILD_DIR)
    FileUtils.mkdir_p(OUTPUT_DIR)

    entries = BookContent.collect_entries(CONTENT_ROOT)

    markdown_path = BUILD_DIR.join('algorithms-for-modern-hardware.md')
    write_markdown(entries, markdown_path)

    pdf_path = BUILD_DIR.join('algorithms-for-modern-hardware.pdf')
    compile_pdf(markdown_path, pdf_path)

    FileUtils.cp(pdf_path, OUTPUT_DIR)
    puts "PDF created at #{OUTPUT_DIR.join(pdf_path.basename)}"
  end

  def write_markdown(entries, markdown_path)
    File.open(markdown_path, 'w') do |out|
      out.puts <<~'YAML'
        ---
        title: "Algorithms for Modern Hardware"
        lang: en
        ---
      YAML

      previous = nil

      entries.each do |entry|
        title = entry.meta['title'] || entry.path.basename(sub_ext: '.md').to_s
        next if title.nil? || title.strip.empty?

        if section_break?(previous, entry)
          out.puts "\\clearpage"
          out.puts
        end

        heading = heading_for(entry, title)
        out.puts heading if heading
        body = rewrite_body(entry)
        out.puts body.rstrip
        out.puts

        previous = entry
      end
    end
  end

  def heading_for(entry, title)
    if entry.kind == :index
      return nil if entry.depth == 1
      level = entry.depth - 1
    else
      level = entry.depth
    end

    level = [[level, 1].max, 6].min
    '#' * level + ' ' + title + "\n"
  end

  def section_break?(previous_entry, current_entry)
    return false unless previous_entry
    previous_entry.kind == :index && previous_entry.depth == 2 && current_entry.kind == :index
  end

  def rewrite_body(entry)
    body = entry.body.dup
    route = BookContent.route_for(entry.path, CONTENT_ROOT)

    processed = body.gsub(IMAGE_PATTERN) do
      alt = Regexp.last_match(1)
      target, anchor, title = parse_target(Regexp.last_match(2))
      resolved = resolve_media_path(route, target)
      warn "[pdf] missing media for #{entry.path}: #{target}" if resolved == target && !external?(target)
      next Regexp.last_match(0) unless resolved
      rebuilt = resolved.dup
      rebuilt << "##{anchor}" if anchor && !anchor.empty?
      rebuilt << %{ "#{title}"} if title
      "![#{alt}](#{rebuilt})"
    end

    processed = processed.gsub(/\\begin\{cases\}(.*?)\\end\{cases\}/m) do |block|
      block
        .gsub('&&', '&')
        .gsub(/&\s*([^&]+?)\s*&\s*\\text\{([^}]*)\}/) do
          condition = Regexp.last_match(1).strip
          description = Regexp.last_match(2).strip
          "& #{condition} \\text{#{description}}"
        end
    end

    processed = processed.gsub(/\\\[(.*?)\\\]/m) do |block|
      block.gsub('&&', '&\\quad ')
    end

    processed = FRACTIONS.reduce(processed.gsub('\\\\%', '\\%')) do |memo, (char, latex)|
      memo.gsub(char, latex)
    end

    BOX_DRAWING_MAP.reduce(processed) do |memo, (glyph, fallback)|
      memo.gsub(glyph, fallback)
    end
  end

  def parse_target(raw)
    text = raw.strip
    title = nil
    if text =~ /\s+"([^"]*)"\s*$/
      title = Regexp.last_match(1)
      text = text[0...Regexp.last_match.begin(0)].strip
    end
    path, anchor = text.split('#', 2)
    [path, anchor, title]
  end

  def external?(target)
    target.nil? || target.empty? || target.start_with?('#') || target =~ %r{^[a-z][a-z0-9+\-.]*:}i
  end

  def resolve_media_path(route, target)
    return target if external?(target)

    route_path = Pathname.new(route.to_s)
    resolved_route = (route_path + target.gsub(/\\/, '/')).cleanpath

    file = STATIC_PATHS.map { |base| base.join(resolved_route) }.find(&:file?)
    return target unless file

    usable = ensure_supported_image(resolved_route, file)
    usable.relative_path_from(BUILD_DIR).to_s.tr('\\', '/')
  end

  def ensure_supported_image(route, file)
    return file unless file.extname.downcase == '.webp'

    relative_png = route.sub_ext('.png')
    target = BUILD_DIR.join('media', relative_png)
    FileUtils.mkdir_p(target.dirname)

    unless target.exist?
      system('magick', file.to_s, target.to_s) || warn("[pdf] webp conversion failed for #{file}")
    end

    target.exist? ? target : file
  end

  def compile_pdf(markdown_path, pdf_path)
    fonts_path = ROOT.join('themes', 'algorithmica', 'static', 'fonts')
    mono_opts = MONOFONT_OPTS.dup
    mono_opts += ",Path=#{fonts_path}/" unless mono_opts.include?('Path=')
    mono_opts += ",Extension=.#{MONOFONT_EXT}" unless mono_opts.include?('Extension=')

    command = [
      'pandoc',
      markdown_path.basename.to_s,
      "--output=#{pdf_path.basename}",
      '--pdf-engine=xelatex',
      '--toc',
      '--toc-depth=3',
      "--highlight-style=#{HIGHLIGHT_STYLE}",
      '-V', "code-block-font-size=#{CODE_FONT_SIZE}",
      '-V', "code-block-line-spacing=#{CODE_LINE_SPREAD}",
      '-V', 'mainfont=Crimson Text',
      '-V', "mainfontoptions=Path=#{fonts_path}/,Extension=.ttf,UprightFont=crimson",
      '-V', 'sansfont=Source Sans',
      '-V', "sansfontoptions=Path=#{fonts_path}/,Extension=.ttf,UprightFont=sourcesans",
      '-V', "monofont=#{MONOFONT}",
      '-V', "monofontoptions=#{mono_opts}",
      '-V', "geometry=#{GEOMETRY}",
      '-V', "classoption=#{CLASSOPTIONS}"
    ]

    env = { 'TEXMFVAR' => BUILD_DIR.join('texmf-var').to_s, 'OSFONTDIR' => fonts_path.to_s }
    FileUtils.mkdir_p(env['TEXMFVAR'])
    success = system(env, *command, chdir: BUILD_DIR.to_s)
    abort('pandoc failed') unless success
  end
end

HpcPdf.run if __FILE__ == $PROGRAM_NAME
