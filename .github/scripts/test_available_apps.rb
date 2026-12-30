# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "stringio"
require "tmpdir"
require_relative "update-available-apps"
require_relative "lib/available_apps_store"

class AvailableAppsTest < Minitest::Test
  AppCheck = MajiaCI::AvailableApps
  StoreCheck = MajiaCI::AvailableAppsStore
  NOW = Time.utc(2026, 11, 30, 23, 30)

  def test_distinct_updates_exclude_first_release
    versions = %w[1.0 1.0.0 1.0.1 1.0.2 1.0.3 1.0.4 1.0.5]
    assert_equal "不可使用", AppCheck.use_status(versions: versions)
    assert_equal "可使用", AppCheck.use_status(versions: versions + ["1.1"])
  end

  def test_private_review_rejection_and_verified_empty_are_separate_from_unknown
    assert_equal "待核实", AppCheck.use_status(versions: %w[1.0 1.1], rejected: true)
    assert_equal "待核实", AppCheck.use_status(versions: [])
    assert_nil AppCheck.use_status(versions: nil, rejected: nil)
    assert_nil AppCheck.use_status(versions: nil, rejected: true)
  end

  def test_lookup_miss_cannot_confirm_an_app_has_never_been_published
    store = StoreCheck.new(fetch: ->(_, _) { '{"results":[]}' })
    result = store.check("com.tripdelta.lite.app")
    assert_nil result[:versions]
    assert_nil result[:rejected]
  end

  def test_public_lookup_confirms_jufu_latest_before_history_catches_up
    first = ["1.0", "2026-09-24T08:42:52Z"]
    previous = ["1.0.4", "2026-12-28T15:57:30Z"]
    latest = ["1.0.5", "2026-12-29T14:31:33Z"]
    store = jufu_store("us" => [latest, [previous, first]])

    result = store.check("com.lunelle.lite")
    assert_equal "1.0.5", result[:latest_version]
    assert_nil result[:versions]
  end

  def test_older_storefront_history_does_not_override_newer_lookup
    first = ["1.0", "2026-09-24T08:42:52Z"]
    previous = ["1.0.9", "2026-12-28T15:57:30Z"]
    latest = ["1.0.10", "2026-12-29T14:31:33Z"]
    older = [previous, [previous, first]]
    newer = [latest, [previous, first]]

    [%w[us hk], %w[hk us]].each do |old_country, new_country|
      result = jufu_store(old_country => older, new_country => newer).check("com.lunelle.lite")
      assert_equal "1.0.10", result[:latest_version]
      assert_nil result[:versions]
    end
  end

  def test_matching_storefront_history_fills_in_full_versions
    first = ["1.0", "2026-09-24T08:42:52Z"]
    previous = ["1.0.4", "2026-12-28T15:57:30Z"]
    latest = ["1.0.5", "2026-12-29T14:31:33Z"]
    store = jufu_store("us" => [latest, [previous, first]], "hk" => [latest, [latest, previous, first]])

    assert_equal %w[1.0 1.0.4 1.0.5], store.check("com.lunelle.lite")[:versions]
  end

  private def jufu_store(storefronts)
    bundle_id = "com.lunelle.lite"
    id = "6813407162"
    fetch = lambda do |url, _headers|
      query = URI.decode_www_form(url.query).to_h
      country = query.fetch(url.path == "/lookup" ? "country" : "storefront")
      next unless storefronts.key?(country)

      latest, history = storefronts.fetch(country)
      if url.path == "/lookup"
        { results: [{ trackId: id.to_i, bundleId: bundle_id, version: latest[0],
                      currentVersionReleaseDate: latest[1], releaseDate: "2026-09-24T07:00:00Z" }] }.to_json
      else
        { storePlatformData: { "product-dv" => {
          results: { id => { id: id, bundleId: bundle_id } }, meta: { storefront: { cc: country.upcase } }
        } }, pageData: { id: id, versionHistory: history.map do |version, date|
          { versionString: version, releaseDate: date }
        end } }.to_json
      end
    end
    asc_client = Object.new
    asc_client.define_singleton_method(:paginate) { |*| [] }
    StoreCheck.new(asc_client: asc_client, fetch: fetch)
  end

  def test_asc_rejection_does_not_count_a_developer_withdrawal
    client = Object.new
    client.define_singleton_method(:paginate) do |path, _|
      if path == "/v1/apps"
        [{ "id" => "6822704143", "attributes" => { "bundleId" => "com.tripdelta.lite.app" } }]
      else
        %w[REPLACED_WITH_NEW_VERSION READY_FOR_DISTRIBUTION DEVELOPER_REJECTED].map.with_index do |state, index|
          { "attributes" => { "platform" => "IOS", "versionString" => "1.0.#{index}", "appVersionState" => state } }
        end
      end
    end
    result = StoreCheck.new(asc_client: client).check("com.tripdelta.lite.app")
    assert_equal %w[1.0.0 1.0.1], result[:versions]
    assert_equal false, result[:rejected]
  end

  def test_document_update_leaves_other_text_and_special_app_untouched
    with_repository do |root, path|
      original = File.read(path)
      store = Object.new
      store.define_singleton_method(:check) do |bundle_id|
        raise "unexpected store lookup for #{bundle_id}" unless bundle_id == "com.fylto.lite"

        { versions: %w[1.0 1.1 1.2 1.3 1.4 1.5 1.6], detail: "fixture" }
      end
      runner = AppCheck.new(root: root, store: store, output: StringIO.new)
      assert_equal 1, runner.run(dry_run: true, now: NOW)
      assert_equal original, File.read(path)

      assert_equal 1, runner.run(now: NOW)
      expected = original.sub("11 月 30 日", "12 月 1 日").sub("Fylto | 不可使用", "Fylto | 可使用")
      assert_equal expected, File.read(path)
      assert_equal 0, runner.run(now: NOW)
    end
  end

  def test_new_app_is_discovered_in_sparse_checkout_and_versions_are_preserved
    with_repository do |root, path|
      app = File.join(root, "apps/ddjfx")
      FileUtils.mkdir_p(app)
      File.write(File.join(app, "pubspec.yaml"), "name: ddjfx\n")
      File.write(path, File.read(path) + "\n<!-- app-evidence:start -->\n<!-- app-evidence:end -->\n")
      commit(root, "添加 DDJFX")
      git(root, "sparse-checkout", "set", "--no-cone", "/docs/available-apps.md")
      refute Dir.exist?(app)
      store = Object.new
      store.define_singleton_method(:check) do |bundle_id|
        versions = ["1.0"] if bundle_id == "com.ddjfx.lite"
        { versions: versions, detail: "fixture" }
      end
      runner = AppCheck.new(root: root, store: store, output: StringIO.new)
      runner.run(now: NOW)
      assert_includes File.read(path), "| DDJFX | 不可使用 | 不可上架 |"
      assert_includes File.read(path), "| DDJFX | 1.0 | 0 |"
      previous = File.read(path)
      store.define_singleton_method(:check) { |_| { detail: "未核实" } }
      assert_equal 0, runner.run(now: NOW)
      assert_equal previous, File.read(path)
    end
  end

  def test_document_records_latest_before_history_updates_count_and_status
    with_repository do |root, path|
      File.open(path, "a") do |file|
        file.write <<~MARKDOWN

          <!-- app-evidence:start -->
          | App | iOS 商店版本 | 首发后更新次数 | 最近项目提交 |
          | --- | --- | --- | --- |
          | Fylto | 1.0.5 | 5 | 待核实 |
          <!-- app-evidence:end -->
        MARKDOWN
      end
      store = Object.new
      result = { latest_version: "1.0.6", versions: nil, detail: "版本历史待核实" }
      store.define_singleton_method(:check) { |_| result }
      runner = AppCheck.new(root: root, store: store, output: StringIO.new)

      runner.run(now: NOW)
      partial = File.read(path)
      assert_includes partial, "核对日期为 2026 年 12 月 1 日"
      assert_includes partial, "| Fylto | 1.0.6 | 5 |"
      assert_includes partial, "| Fylto | 不可使用 | 不可上架 |"

      result = { latest_version: "1.0.4", versions: %w[1.0 1.0.1 1.0.2 1.0.3 1.0.4], detail: "地区缓存" }
      runner.run(now: NOW)
      assert_equal partial, File.read(path)

      result = { latest_version: "1.0.6", versions: %w[1.0 1.0.1 1.0.2 1.0.3 1.0.4 1.0.5 1.0.6], detail: "历史已核实" }
      runner.run(now: NOW)
      assert_includes File.read(path), "| Fylto | 1.0.6 | 6 |"
      assert_includes File.read(path), "| Fylto | 可使用 | 不可上架 |"
    end
  end

  def test_only_relevant_runtime_commits_change_integration_status
    with_repository do |root, path|
      store = Object.new
      store.define_singleton_method(:check) { |_| { detail: "未核实" } }
      output = StringIO.new
      runner = AppCheck.new(root: root, store: store, output: output)
      File.write(File.join(root, "apps/filepeek/README.md"), "完整接入 H5")
      commit(root, "记录完整接入 H5")
      assert_equal 0, runner.run(now: NOW)

      File.write(File.join(root, "apps/filepeek/lib/main.dart"), "// H5 entry\n")
      commit(root, "完整接入 H5")
      assert_equal 1, runner.run(now: NOW)
      assert_includes File.read(path), "Fylto | 不可使用 | 可上架"

      File.write(File.join(root, "apps/filepeek/lib/main.dart"), "// partial entry\n")
      commit(root, "调整业务入口\n\nApp-Integration: partial")
      assert_equal 1, runner.run(now: NOW)
      assert_includes File.read(path), "Fylto | 不可使用 | 不可上架"
    end
  end

  private

  def with_repository
    Dir.mktmpdir("available-apps-test-") do |root|
      git(root, "init", "-q")
      FileUtils.mkdir_p(File.join(root, "docs"))
      FileUtils.mkdir_p(File.join(root, "apps/filepeek/lib"))
      path = File.join(root, AppCheck::DOCUMENT)
      File.write(path, <<~MARKDOWN)
        # 状态

        核对日期为 2026 年 11 月 30 日（北京时间）。

        | App | 可使用状态 | 可上架状态 |
        | --- | --- | --- |
        | Fylto | 不可使用 | 不可上架 |
        | Deynu | — | — |
        | 其他特殊应用 | — | — |

        ## 状态定义

        保留该段落。
      MARKDOWN
      commit(root, "initial document")
      yield root, path
    end
  end

  def commit(root, message)
    git(root, "add", "-A")
    git(root, "-c", "user.name=App Check Test", "-c", "user.email=app-check@example.invalid",
        "-c", "commit.gpgSign=false", "commit", "-q", "-m", message)
  end

  def git(root, *arguments)
    output, status = Open3.capture2e("git", "-C", root, *arguments)
    raise output unless status.success?
  end
end
