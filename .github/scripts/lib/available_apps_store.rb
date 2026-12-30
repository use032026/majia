# frozen_string_literal: true

require "json"
require "net/http"
require "time"
require "uri"
require_relative "asc_review_status"

module MajiaCI
  class AvailableAppsStore
    STOREFRONTS = { "us" => "143441", "cn" => "143465", "hk" => "143463" }.freeze
    RELEASED_STATES = %w[
      READY_FOR_DISTRIBUTION READY_FOR_SALE REPLACED_WITH_NEW_VERSION
      DEVELOPER_REMOVED_FROM_SALE REMOVED_FROM_SALE
    ].freeze
    REJECTED_STATES = %w[REJECTED METADATA_REJECTED].freeze
    UNRELEASED_STATES = (%w[
      ACCEPTED DEVELOPER_REJECTED IN_REVIEW INVALID_BINARY PENDING_APPLE_RELEASE
      PENDING_CONTRACT PENDING_DEVELOPER_RELEASE PREORDER_READY_FOR_SALE
      PREPARE_FOR_SUBMISSION PROCESSING_FOR_APP_STORE PROCESSING_FOR_DISTRIBUTION
      READY_FOR_REVIEW WAITING_FOR_EXPORT_COMPLIANCE WAITING_FOR_REVIEW
    ] + REJECTED_STATES).freeze
    KNOWN_STATES = (RELEASED_STATES + UNRELEASED_STATES).freeze
    NETWORK_ERRORS = [
      SocketError, SystemCallError, Timeout::Error, IOError, OpenSSL::SSL::SSLError,
      Net::HTTPBadResponse, Net::ProtocolError
    ].freeze

    def initialize(asc_client: nil, fetch: nil)
      @asc_client = asc_client
      @fetch = fetch || method(:get)
    end

    def check(bundle_id)
      unless bundle_id.is_a?(String) && bundle_id.match?(ASCReviewStatus::BUNDLE_ID_PATTERN)
        return { versions: nil, rejected: nil, detail: "缺少有效的 iOS Bundle ID" }
      end

      asc, asc_note = read_asc(bundle_id)
      return asc if asc && asc[:versions] && !asc[:versions].empty?

      # Check the public listing as well before trusting an empty ASC release list.
      public_release = read_public(bundle_id)
      return asc if asc && !public_release

      return public_release.merge(rejected: asc&.fetch(:rejected)) if public_release

      detail = [asc_note, "Apple US/CN/HK 公开查询未核实上架记录"].compact.join("；")
      { versions: nil, rejected: nil, detail: detail }
    end

    private

    def read_asc(bundle_id)
      client = @asc_client || environment_client(bundle_id)
      return [nil, nil] unless client

      app = ASCReviewStatus.resolve_app(client, bundle_id)
      unless app.is_a?(Hash) && numeric_id?(app["id"]) && app.dig("attributes", "bundleId") == bundle_id
        return [nil, "ASC 应用身份未核实"]
      end

      app_id = app.fetch("id")
      resources = client.paginate("/v1/apps/#{app_id}/appStoreVersions", {
        "filter[platform]" => "IOS", "limit" => "200",
        "fields[appStoreVersions]" => "platform,versionString,appVersionState,createdDate"
      })
      rows = resources.map { |resource| resource["attributes"] if resource.is_a?(Hash) }
      unless rows.all? { |row| row.is_a?(Hash) && row["platform"] == "IOS" && version_key(row["versionString"]) }
        return [nil, "ASC 版本记录无法核实"]
      end

      latest = rows.max_by { |row| [version_key(row["versionString"]), row["createdDate"].to_s] }
      state = latest&.fetch("appVersionState", nil)
      rejected = REJECTED_STATES.include?(state) if KNOWN_STATES.include?(state)
      complete = rows.all? { |row| KNOWN_STATES.include?(row["appVersionState"]) }
      versions = if complete
                   distinct_versions(rows.filter_map do |row|
                     row["versionString"] if RELEASED_STATES.include?(row["appVersionState"])
                   end)
                 end
      detail = KNOWN_STATES.include?(state) ? "ASC iOS 版本状态 #{state}" : "ASC iOS 版本记录"
      detail += "，存在未知状态" unless complete
      [{ versions: versions, rejected: rejected, detail: detail }, detail]
    rescue ASCStatusError, KeyError, TypeError, JSON::ParserError, *NETWORK_ERRORS
      [nil, "ASC 读取失败"]
    end

    def environment_client(bundle_id)
      key_id, issuer_id, secret = %w[ASC_KEY_ID ASC_ISSUER_ID ASC_API_KEY_P8].map { |name| ENV[name].to_s }
      return if [key_id, issuer_id, secret].any?(&:empty?)

      ASCReviewStatus.validate_inputs!(bundle_id: bundle_id, marketing_version: "", key_id: key_id, issuer_id: issuer_id)
      key = ASCReviewStatus.normalize_private_key(secret)
      ASCReadClient.new(key: key, key_id: key_id, issuer_id: issuer_id)
    end

    def read_public(bundle_id)
      found = false
      candidates = STOREFRONTS.filter_map do |country, storefront_id|
        lookup_url = URI("https://itunes.apple.com/lookup")
        lookup_url.query = URI.encode_www_form("bundleId" => bundle_id, "country" => country)
        document = json(lookup_url, { "Accept" => "application/json" })
        listings = document&.fetch("results", nil)
        next unless listings.is_a?(Array)

        matches = listings.select { |row| row.is_a?(Hash) && row["bundleId"] == bundle_id }
        next if matches.empty?

        found = true
        next unless matches.length == 1

        listing = matches.first
        next unless numeric_id?(listing["trackId"].to_s) && version_key(listing["version"])

        released_at = time(listing["currentVersionReleaseDate"])
        next unless released_at && released_at <= Time.now

        [listing, storefront_id, country]
      end
      return unless found

      newest = candidates.max_by { |listing, _, _| version_key(listing["version"]) }
      unless newest
        return { versions: nil, detail: "Apple 公开查询未核实当前已发布版本" }
      end

      latest = newest.first.fetch("version")
      candidates.each do |listing, storefront_id, country|
        next unless version_key(listing["version"]) == version_key(latest)

        versions = public_versions(listing, storefront_id, country, bundle_id)
        if versions
          return { latest_version: listing["version"], versions: versions,
                   detail: "App Store #{country.upcase} 版本历史已核对首发和当前版本" }
        end
      end

      { latest_version: latest, versions: nil,
        detail: "App Store #{newest.last.upcase} 已核实当前版本 #{latest}，完整版本历史待核实" }
    end

    def public_versions(listing, storefront_id, country, bundle_id)
      id = listing["trackId"].to_s
      return unless numeric_id?(id)

      url = URI("https://apps.apple.com/#{country}/app/id#{id}?storefront=#{country}")
      document = json(url, { "X-Apple-Store-Front" => "#{storefront_id}-1,29", "Accept" => "application/json" })
      return unless document

      identity = document.dig("storePlatformData", "product-dv", "results", id)
      storefront = document.dig("storePlatformData", "product-dv", "meta", "storefront")
      page = document["pageData"]
      return unless identity.is_a?(Hash) && identity["id"].to_s == id && identity["bundleId"] == bundle_id &&
                    storefront.is_a?(Hash) && storefront["cc"].to_s.downcase == country &&
                    page.is_a?(Hash) && page["id"].to_s == id

      history = page["versionHistory"]
      return unless history.is_a?(Array) && !history.empty?

      rows = history.map do |row|
        return unless row.is_a?(Hash) && version_key(row["versionString"]) && (released_at = time(row["releaseDate"]))

        [released_at, row["versionString"]]
      end
      current_date = time(listing["currentVersionReleaseDate"])
      first_date = time(listing["releaseDate"])
      newest, oldest = rows.max, rows.min
      return unless newest.first == current_date && version_key(newest.last) == version_key(listing["version"]) && first_date

      # Lookup can expose midnight for the first release while the history contains
      # its precise time. A newer oldest entry indicates a potentially truncated history.
      return unless (0...86_400).cover?(oldest.first - first_date)

      distinct_versions(rows.sort.map(&:last))
    rescue TypeError
      nil
    end

    def version_key(version)
      return unless version.is_a?(String) && version.match?(ASCReviewStatus::VERSION_PATTERN)

      parts = version.split(".").map(&:to_i)
      parts.fill(0, parts.length...3)
    end

    def distinct_versions(versions)
      versions.uniq { |version| version_key(version) }.sort_by { |version| version_key(version) }
    end

    def numeric_id?(id)
      id.is_a?(String) && id.match?(/\A[1-9]\d{0,19}\z/)
    end

    def time(value)
      Time.iso8601(value) if value.is_a?(String)
    rescue ArgumentError
      nil
    end

    def json(uri, headers)
      body = @fetch.call(uri, headers)
      return unless body

      document = JSON.parse(body)
      document if document.is_a?(Hash)
    rescue JSON::ParserError, *NETWORK_ERRORS
      nil
    end

    def get(uri, headers)
      request = Net::HTTP::Get.new(uri, headers)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 4, read_timeout: 6) do |http|
        http.max_retries = 0
        http.request(request)
      end
      response.body if response.is_a?(Net::HTTPSuccess)
    end
  end
end
