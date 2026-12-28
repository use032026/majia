# frozen_string_literal: true

require "json"

module MajiaCI
  module IOSReleaseApps
    module_function

    APPS = {
      "ddjfx-production" => {
        "app_key" => "ddjfx",
        "app_name" => "DDJFX",
        "project_directory" => "apps/ddjfx",
        "container_path" => "apps/ddjfx/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/ddjfx/app-store/metadata.yml"
      },
      "diary-production" => {
        "app_key" => "diary",
        "app_name" => "DIAFX",
        "project_directory" => "apps/Diary",
        "container_path" => "apps/Diary/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/Diary/app-store/metadata.yml"
      },
      "isdfx-production" => {
        "app_key" => "isdfx",
        "app_name" => "ISDFX",
        "project_directory" => "apps/isdfx",
        "container_path" => "apps/isdfx/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/isdfx/app-store/metadata.yml"
      },
      "langpack-production" => {
        "app_key" => "langpack",
        "app_name" => "TRAFX",
        "project_directory" => "apps/langpack",
        "container_path" => "apps/langpack/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/langpack/app-store/metadata.yml"
      },
      "looters-production" => {
        "app_key" => "looters",
        "app_name" => "PJRFX",
        "project_directory" => "apps/looters",
        "container_path" => "apps/looters/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/looters/app-store/metadata.yml"
      },
      "xjdfx-production" => {
        "app_key" => "xjdfx",
        "app_name" => "XJDFX",
        "project_directory" => "apps/xjdfx",
        "container_path" => "apps/xjdfx/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/xjdfx/app-store/metadata.yml"
      },
      "photoreport-production" => {
        "app_key" => "photoreport",
        "app_name" => "JOVFX",
        "project_directory" => "apps/photoreport",
        "container_path" => "apps/photoreport/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/photoreport/app-store/metadata.yml"
      },
      "almanac-production" => {
        "app_key" => "almanac",
        "app_name" => "Deynu",
        "automatic_release" => true,
        "project_directory" => "apps/almanac",
        "container_path" => "apps/almanac/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/almanac/app-store/metadata.yml"
      },
      "cleantrail-production" => {
        "app_key" => "cleantrail",
        "app_name" => "ASTFX",
        "project_directory" => "apps/cleantrail/cleantrail",
        "container_path" => "apps/cleantrail/cleantrail/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/cleantrail/cleantrail/app-store/metadata.yml"
      },
      "filepeek-production" => {
        "app_key" => "filepeek",
        "app_name" => "Fylto",
        "project_directory" => "apps/filepeek",
        "container_path" => "apps/filepeek/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/filepeek/app-store/metadata.yml"
      },
      "photo-production" => {
        "app_key" => "photo",
        "app_name" => "Jufu",
        "project_directory" => "apps/photo",
        "container_path" => "apps/photo/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/photo/app-store/metadata.yml"
      },
      "hearthio-production" => {
        "app_key" => "hearthio",
        "app_name" => "LAURUS",
        "project_directory" => "apps/donesome/Hearthio",
        "container_path" => "apps/donesome/Hearthio/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/donesome/Hearthio/app-store/metadata.yml"
      },
      "tripcost-production" => {
        "app_key" => "tripcost",
        "app_name" => "RhinoSmart",
        "project_directory" => "apps/tripcost",
        "container_path" => "apps/tripcost/ios/Runner.xcworkspace",
        "targets" => [
          { "suffix" => "", "target" => "Runner", "profile_alias" => "app" },
          { "suffix" => ".widget", "target" => "AppWidget", "profile_alias" => "widget" }
        ],
        "metadata_template" => "apps/tripcost/app-store/metadata.yml"
      },
      "tripdelta-production" => {
        "app_key" => "tripdelta",
        "app_name" => "Trip Delta",
        "project_directory" => "apps/trip_delta",
        "container_path" => "apps/trip_delta/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/trip_delta/app-store/metadata.yml"
      },
      "steady-production" => {
        "app_key" => "steady21",
        "app_name" => "Steady21",
        "project_directory" => "apps/steady21",
        "container_path" => "apps/steady21/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/steady21/app-store/metadata.yml"
      },
      "sdpacket-production" => {
        "app_key" => "sdpacket",
        "app_name" => "KIFXPRO",
        "project_directory" => "apps/sdpacket",
        "container_path" => "apps/sdpacket/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/sdpacket/app-store/metadata.yml"
      },
      "plotproof_lab-production" => {
        "app_key" => "plotproof-lab",
        "app_name" => "PlotProof Lab",
        "project_directory" => "apps/plotproof_lab/plotproof_lab",
        "container_path" => "apps/plotproof_lab/plotproof_lab/ios/Runner.xcworkspace",
        "targets" => [{ "suffix" => "", "target" => "Runner", "profile_alias" => "app" }],
        "metadata_template" => "apps/plotproof_lab/plotproof_lab/app-store/metadata.yml"
      }
    }.freeze

    def fetch(environment, error_class: KeyError)
      APPS.fetch(environment) do
        raise error_class, "unsupported app environment #{environment.inspect}"
      end
    end

    def targets_json(app)
      JSON.generate(app.fetch("targets"))
    end

    def automatic_release_for(app_key)
      app = APPS.values.find { |entry| entry.fetch("app_key") == app_key }
      app ? app.fetch("automatic_release", true) : true
    end
  end
end
