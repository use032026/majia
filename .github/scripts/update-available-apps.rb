#!/usr/bin/env ruby
# frozen_string_literal: true

require "open3"
require "optparse"
require "tempfile"

module MajiaCI
  class AvailableApps
    ROOT = File.expand_path("../..", __dir__)
    DOCUMENT = "docs/available-apps.md"
    APPS = {
      "Fylto" => ["apps/filepeek", "com.fylto.lite"],
      "Deynu" => ["apps/almanac", "com.almanac.lite"],
      "Jufu" => ["apps/photo", "com.lunelle.lite"],
      "Hearthio" => ["apps/donesome/Hearthio", "com.Hearthio.lite"],
      "RhinoSmart" => ["apps/tripcost", "com.tripcost.lite"],
      "Trip Delta" => ["apps/trip_delta", "com.tripdelta.lite.app"],
      "Steady21" => ["apps/steady21", "com.steady.lite.app"],
      "KIFXPRO" => ["apps/sdpacket", "com.kifxpro.lite"],
      "PlotProof Lab" => ["apps/plotproof_lab/plotproof_lab", "com.unknow.lite"],
      "ASTFX" => ["apps/cleantrail/cleantrail", "com.astfx.lite"],
      "LangPack" => ["apps/langpack", "com.trafx.lite"],
      "JOVFX" => ["apps/photoreport", "com.jovfx.lite"],
      "PJRFX" => ["apps/looters", "com.pgrfx.lite"],
      "DIAFX" => ["apps/Diary", "com.diafx.lite"],
      "ReaderEdit" => ["apps/ReaderEdit"],
      "Somniloquy" => ["apps/Somniloquy"],
      "Refqo" => ["apps/refqo"],
      "ISDFX（ID Fixture）" => ["apps/isdfx", "com.isdfx.lite"],
      "DDJFX" => ["apps/ddjfx", "com.ddjfx.lite"],
      "XJDFX" => ["apps/xjdfx", "com.xdjfx.lite"],
      "VTRFX" => ["apps/vtrfx", "com.vtrfx.lite"],
      "CoCFX" => ["apps/cocfx"]
    }.freeze
    DETAILS = /(?<=<!-- app-evidence:start -->\n).*?(?=<!-- app-evidence:end -->)/m

    TABLE = /^\| App \| 可使用状态 \| 可上架状态 \|\r?\n\| --- \| --- \| --- \|\r?\n(?<rows>(?:\|[^\r\n]+\|\r?\n)+)/
    ROW = /^(?<before>\| (?<name>[^|]+?) \| )(?<use>[^|]+?)(?<separator> \| )(?<integration>[^|]+?)(?<after> \|\r?\n)$/
    CHECK_DATE = /^核对日期为 \d{4} 年 \d{1,2} 月 \d{1,2} 日（北京时间）。(?=\r?$)/
    COMPLETE = /(?:完整接入|完成(?:了)?接入).{0,24}(?:h5|flutter)|(?:h5|flutter).{0,24}(?:完整接入|接入完成)|\b(?:complete|finish)\s+(?:the\s+)?(?:h5|flutter)\s+integration\b/i
    PARTIAL = /(?:部分接入|仅接入|只接入).{0,24}(?:h5|flutter)|(?:h5|flutter).{0,24}(?:部分接入|接入部分)|\bpartial\s+(?:h5|flutter)\s+integration\b/i
    REMOVED = /(?:移除|撤除|删除|回滚|\bremove|\brevert).{0,60}(?:h5|stmini|网页启动|业务网页|flutter\s+(?:host|module|integration))/i
    HISTORY_PREFILTER = "接入|移除|撤除|删除|回滚|integration|remove|revert|App-Integration:"

    # Current production references. An old integration commit alone is insufficient.
    REFERENCE = {
      "apps/tripcost" => ["f89409b9", {
        "lib/main.dart" => [/kDebugMode/, /TRIPCOST_H5_STARTUP/, /runApp\(const TripCostH5App\(/],
        "lib/features/startup/application/stmini_web_host.dart" => [/StminiFlutter\.openWeb\(/]
      }],
      "apps/filepeek" => ["96c06f31", {
        "lib/main.dart" => [/runApp\(PtdfxStartup\(/],
        "lib/web_startup.dart" => [/openHome\(/, /StartupSide\.b/, /siteUpdateTimeout/],
        "lib/stmini_web_host.dart" => [/StminiFlutter\.openWeb\(/, /startup-complete/, /getCustomerPageSession/],
        "packages/stmini_flutter/ios/Classes/Web/OnlineWebViewController.swift" => [/func webViewWebContentProcessDidTerminate/]
      }],
      "apps/trip_delta" => ["22a3219", {
        "lib/main.dart" => [/web_startup\.dart/, /TripDeltaStartup/],
        "lib/web_startup.dart" => [/openHome\(/, /SiteUpdate/],
        "lib/stmini_web_host.dart" => [/StminiFlutter\.openWeb\(/, /startup-complete/, /sessionDomainSubstring/],
        "packages/stmini_flutter/ios/Classes/Web/OnlineWebViewController.swift" => [/webViewWebContentProcessDidTerminate/]
      }],
      "apps/donesome/Hearthio" => ["f137016", {
        "lib/main.dart" => [/StminiFlutter\.initialize\(/, /StminiFlutter\.openMini\(/, /await _launchKifxMini\(/],
        "pubspec.yaml" => [/stmini_flutter:/],
        "packages/stmini_flutter/ios/Classes/StminiFlutterPlugin.swift" => [/openMini/],
        "packages/stmini_flutter/ios/STMini/classes/frame/WebView/WebCrl/Miniprogram/STWebMiniprogramCrl.swift" => [/retryForegroundProcessProbeOrRecover/]
      }]
    }.freeze

    def initialize(store:, root: ROOT, output: $stdout)
      @store = store
      @root = root
      @output = output
    end

    def run(dry_run: false, now: Time.now)
      path = File.join(@root, DOCUMENT)
      original = File.read(path, encoding: "UTF-8")
      table = original.match(TABLE) or raise ArgumentError, "找不到应用状态表"
      rows = table[:rows].lines.map do |line|
        line.match(ROW) or raise ArgumentError, "应用状态表存在不支持的行格式"
      end
      names = rows.map { |row| row[:name] }
      raise ArgumentError, "应用状态表存在重复名称" unless names.uniq == names
      raise ArgumentError, "找不到核对日期" unless original.match?(CHECK_DATE)

      @revision = git("rev-parse", "--verify", "HEAD").strip
      @output.puts "检查 Git #{revision[0, 7]}#{dry_run ? '（预览）' : ''}"
      @apps = APPS.dup
      @details = []
      @previous_details = original[DETAILS].to_s.lines
      @show_details = original.match?(DETAILS)
      append_projects(rows, names)
      changes = 0
      verified = 0
      updated_rows = rows.map do |row|
        use, integration, latest_version = check_row(row)
        verified += 1 if use || integration || latest_version
        use ||= row[:use]
        integration ||= row[:integration]
        changes += 1 if !names.include?(row[:name]) || use != row[:use] || integration != row[:integration]
        "#{row[:before]}#{use}#{row[:separator]}#{integration}#{row[:after]}"
      end.join
      updated = original.dup
      updated[table.begin(:rows)...table.end(:rows)] = updated_rows
      if @show_details
        header = "| App | iOS 商店版本 | 首发后更新次数 | 最近项目提交 |\n| --- | --- | --- | --- |\n"
        updated.sub!(DETAILS) { header + @details.join }
      end
      if verified.positive?
        date = now.getlocal("+08:00")
        label = "核对日期为 #{date.year} 年 #{date.month} 月 #{date.day} 日（北京时间）。"
        updated.sub!(CHECK_DATE, label)
      end
      @output.puts "#{changes} 条应用登记#{dry_run ? '预计变化' : '有变化'}，#{verified} 款 App 至少有一列获得核验证据。"
      write_document(path, original, updated) unless dry_run || updated == original
      changes
    end

    def self.use_status(result)
      return unless result[:versions]
      return "待核实" if result[:rejected] || result[:versions].empty?

      count = result[:versions].uniq { |version| version_key(version) }.length
      count > 6 ? "可使用" : "不可使用" # First release is not an update.
    end

    def self.version_key(version)
      version.split(".").values_at(0, 1, 2).map(&:to_i)
    end

    private

    attr_reader :revision

    def append_projects(rows, names)
      directories = git("ls-tree", "-d", "--name-only", revision, "--", "apps/").lines.map do |line|
        line.strip.delete_prefix("apps/")
      end
      known = APPS.values.map { |path, _| path.split("/")[1] }
      (directories - known).each do |directory|
        path = "apps/#{directory}"
        next unless reference_matches?(path, "pubspec.yaml", [/^name:/])

        # Only use an unambiguous candidate, then verify its identity against Apple.
        project, found = git_process("show", "#{revision}:#{path}/ios/Runner.xcodeproj/project.pbxproj")
        ids = project.scan(/PRODUCT_BUNDLE_IDENTIFIER = "?(com\.[\w.-]+)"?;/).flatten.uniq
        ids.reject! { |id| id.match?(/\Acom\.example\.|\.(?:RunnerTests|widget)\z/i) }
        bundle_id = ids.first if found.success? && ids.one?
        @apps[directory] ||= [path, bundle_id]
      end
      @apps.each do |name, (path, _)|
        next if names.include?(name) || !directories.include?(path.split("/")[1])

        row = "| #{name} | 待核实 | 不可上架#{rows.first[:after]}"
        rows << row.match(ROW)
        @output.puts "新增登记 #{name}（#{path}）"
      end
    end

    def check_row(row)
      name = row[:name]
      if name == "Deynu" || (row[:use] == "—" && row[:integration] == "—")
        @output.puts "#{name}：特殊留空"
        return [nil, nil]
      end

      app_path, bundle_id = @apps[name]
      unless app_path
        @output.puts "#{name}：缺少应用映射，沿用登记"
        return [nil, nil]
      end
      result = if bundle_id
                 @store.check(bundle_id)
               else
                 { detail: "生产 App Store Bundle ID 待核实" }
               end
      previous = @previous_details.find { |line| line.start_with?("| #{name} |") }
      previous_release = previous ? previous.split(" | ")[1, 2] : []
      result = release_evidence(result, previous_release.first)
      use = self.class.use_status(result)
      integration, evidence = integration_status(app_path)
      record_detail(name, app_path, result, previous_release) if @show_details
      release_detail = result[:detail]
      if result[:versions]&.any?
        release_detail = "#{result[:versions].length} 个已发布版本，#{release_detail}"
      end
      @output.puts "#{name}：#{use || "沿用#{row[:use]}"}（#{release_detail}），" \
                   "#{integration || "沿用#{row[:integration]}"}（#{evidence}）"
      [use, integration, result[:latest_version]]
    end

    def release_evidence(result, previous_version)
      latest = result[:latest_version] || result[:versions]&.last
      if latest && previous_version&.match?(/\A\d+(?:\.\d+){0,2}\z/) &&
         (self.class.version_key(latest) <=> self.class.version_key(previous_version)).negative?
        return { versions: nil, detail: "#{result[:detail]}，查询版本早于已核实的 #{previous_version}，沿用登记" }
      end

      result.merge(latest_version: latest)
    end

    def record_detail(name, app_path, result, previous_release)
      versions = result[:versions]
      latest = result[:latest_version]
      previous_version, previous_count = previous_release if versions.nil?
      count = versions.length - 1 if versions&.any?
      latest ||= previous_version || "待核实"
      count ||= previous_count || "—"
      # Git's default abbreviation length depends on the local object count.
      commit = git("log", "-1", "--abbrev=8", "--format=%h %s", revision, "--", "#{app_path}/lib", "#{app_path}/ios/Runner",
                   "#{app_path}/android/app/src/main", "#{app_path}/pubspec.yaml").strip
      commit = commit.empty? ? "待核实" : commit.gsub("|", "\\|")
      @details << "| #{name} | #{latest} | #{count} | #{commit} |\n"
    end

    def integration_status(app_path)
      anchor, files = REFERENCE[app_path]
      history = git("log", "--no-merges", "--extended-regexp", "--regexp-ignore-case", "--grep=#{HISTORY_PREFILTER}",
                    "--format=%H%x1f%s%x1f%(trailers:key=App-Integration,valueonly,separator=%x2C)%x1e",
                    revision, "--", app_path)
      history.split("\x1e").each do |entry|
        sha, subject, trailer = entry.strip.split("\x1f", 3)
        decision = integration_decision(subject.to_s, trailer.to_s)
        next unless decision && runtime_changed?(sha, app_path)

        break if anchor && git_process("merge-base", "--is-ancestor", sha, anchor).last.success?
        return ["不可上架", "部分接入提交 #{sha[0, 7]}"] if decision == :partial
        return [nil, "已移除或回滚接入，提交 #{sha[0, 7]}"] if decision == :removed
        return ["可上架", "完整接入提交 #{sha[0, 7]}"]
      end

      if anchor && ancestor?(anchor) && files.all? { |file, patterns| reference_matches?(app_path, file, patterns) }
        return ["不可上架", "部分接入 #{anchor}，H5 仅在 iOS Debug 启用"] if app_path == "apps/tripcost"

        return ["可上架", "当前生产入口与容器核验通过，提交 #{anchor}"]
      end

      [nil, "当前 Git 缺少可定级的生产接入证据"]
    end

    def integration_decision(subject, trailer)
      return :removed if subject.match?(REMOVED) || trailer == "removed"
      return if subject.match?(/\b(?:revert|undo)\b|回滚|尚未|未完成|待接入|计划接入|准备接入/i)
      return :partial if trailer == "partial" || subject.match?(PARTIAL)
      return :complete if trailer == "complete" || subject.match?(COMPLETE)

      nil
    end

    def runtime_changed?(sha, app_path)
      git("diff-tree", "--root", "--no-commit-id", "--name-only", "-r", sha, "--", app_path).lines.any? do |line|
        relative = line.strip.delete_prefix("#{app_path}/")
        relative.match?(%r{\A(?:lib/|ios/Runner/|android/app/src/main/|packages/[^/]+/(?:lib|ios)/|pubspec\.yaml\z)})
      end
    end

    def reference_matches?(app_path, file, patterns)
      source, status = git_process("show", "#{revision}:#{app_path}/#{file}")
      status.success? && patterns.all? { |pattern| source.match?(pattern) }
    end

    def ancestor?(commit)
      _, status = git_process("merge-base", "--is-ancestor", commit, revision)
      status.success?
    end

    def git(*arguments)
      output, status = git_process(*arguments)
      raise IOError, "Git #{arguments.first} failed (#{status.exitstatus})" unless status.success?

      output
    end

    def git_process(*arguments)
      Open3.capture3("git", "-C", @root, *arguments).then { |output, _, status| [output, status] }
    end

    def write_document(path, original, updated)
      Tempfile.create([".available-apps-", ".md"], File.dirname(path), encoding: "UTF-8") do |file|
        file.chmod(File.stat(path).mode & 0o777)
        file.write(updated)
        file.flush
        raise IOError, "状态表在核对期间被修改，请重新运行" unless File.read(path, encoding: "UTF-8") == original

        File.rename(file.path, path)
      end
      @output.puts "已写入 #{DOCUMENT}"
    end
  end
end

if $PROGRAM_NAME == __FILE__
  options = {}
  root = MajiaCI::AvailableApps::ROOT
  parser = OptionParser.new do |cli|
    cli.banner = "Usage: ruby .github/scripts/update-available-apps.rb [--dry-run] [--root PATH]"
    cli.on("--root PATH", "指定需要核对的 Git 工作树") { |path| root = File.expand_path(path) }
    cli.on("--dry-run", "检查并报告，不写入 Markdown") { options[:dry_run] = true }
  end
  begin
    parser.parse!
    raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

    require File.join(root, ".github/scripts/lib/available_apps_store")
    MajiaCI::AvailableApps.new(root: root, store: MajiaCI::AvailableAppsStore.new).run(**options)
  rescue OptionParser::ParseError, ArgumentError, IOError, SystemCallError => error
    warn error.message
    exit 1
  end
end
