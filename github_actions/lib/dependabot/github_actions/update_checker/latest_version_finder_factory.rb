# typed: strong
# frozen_string_literal: true

require "sorbet-runtime"

require "dependabot/github_actions/update_checker"

module Dependabot
  module GithubActions
    class UpdateChecker
      class LatestVersionFinderFactory
        extend T::Sig

        sig do
          params(
            dependency: Dependabot::Dependency,
            credentials: T::Array[Dependabot::Credential],
            dependency_files: T::Array[Dependabot::DependencyFile],
            security_advisories: T::Array[Dependabot::SecurityAdvisory],
            ignored_versions: T::Array[String],
            raise_on_ignored: T::Boolean,
            cooldown_options: T.nilable(Dependabot::Package::ReleaseCooldownOptions),
            git_metadata_fetcher: Dependabot::GitMetadataFetcher
          ).void
        end
        def initialize(
          dependency:,
          credentials:,
          dependency_files:,
          security_advisories:,
          ignored_versions:,
          raise_on_ignored:,
          cooldown_options:,
          git_metadata_fetcher:
        )
          @dependency = dependency
          @credentials = credentials
          @dependency_files = dependency_files
          @security_advisories = security_advisories
          @ignored_versions = ignored_versions
          @raise_on_ignored = raise_on_ignored
          @cooldown_options = cooldown_options
          @git_metadata_fetcher = git_metadata_fetcher
          @source_finders = T.let(
            {},
            T::Hash[
              [T::Hash[Symbol, String], String, T.nilable(Dependabot::Version)],
              LatestVersionFinder
            ]
          )
        end

        sig do
          params(
            dependency: Dependabot::Dependency,
            minimum_version: T.nilable(Dependabot::Version),
            ref_classifier: T.nilable(RefClassifier)
          ).returns(LatestVersionFinder)
        end
        def build(dependency, minimum_version: nil, ref_classifier: nil)
          LatestVersionFinder.new(
            dependency: dependency,
            credentials: @credentials,
            dependency_files: @dependency_files,
            security_advisories: @security_advisories,
            ignored_versions: @ignored_versions,
            raise_on_ignored: @raise_on_ignored,
            cooldown_options: @cooldown_options,
            git_metadata_fetcher: @git_metadata_fetcher,
            minimum_version: minimum_version,
            ref_classifier: ref_classifier
          )
        end

        sig do
          params(
            source: T::Hash[Symbol, String],
            ref: String,
            minimum_version: T.nilable(Dependabot::Version),
            ref_classifier: T.nilable(RefClassifier)
          ).returns(LatestVersionFinder)
        end
        def for_source(source, ref, minimum_version: nil, ref_classifier: nil)
          dependency = per_source_dependency(source, ref)
          @source_finders[[source, ref, minimum_version]] ||=
            build(dependency, minimum_version: minimum_version, ref_classifier: ref_classifier)
        end

        private

        sig do
          params(source: T::Hash[Symbol, String], ref: String)
            .returns(Dependabot::Dependency)
        end
        def per_source_dependency(source, ref)
          Dependabot::Dependency.new(
            name: @dependency.name,
            version: Dependabot::GithubActions::Version.remove_leading_v(ref).to_s,
            requirements: [{ requirement: nil, groups: [], source: source, file: nil, metadata: {} }],
            package_manager: @dependency.package_manager
          )
        end
      end
    end
  end
end
