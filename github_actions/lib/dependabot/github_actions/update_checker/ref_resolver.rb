# typed: strong
# frozen_string_literal: true

require "dependabot/github_actions/update_checker"

module Dependabot
  module GithubActions
    class UpdateChecker
      class RefResolver
        extend T::Sig

        sig do
          params(
            dependency: Dependabot::Dependency,
            source: UpdateChecker::GitSource,
            ref: String
          ).returns(Dependabot::Dependency)
        end
        def self.source_dependency(dependency, source, ref)
          version = RefClassifier.version_match(ref)&.[](:version) || ref
          Dependabot::Dependency.new(
            name: dependency.name,
            version: Dependabot::GithubActions::Version.remove_leading_v(version).to_s,
            requirements: [{
              requirement: nil,
              groups: [],
              source: source,
              file: nil,
              metadata: {}
            }],
            package_manager: dependency.package_manager
          )
        end

        sig { params(git_metadata_fetcher: Dependabot::GitMetadataFetcher).void }
        def initialize(git_metadata_fetcher:)
          @git_metadata_fetcher = git_metadata_fetcher
          @source_finders = T.let(
            {},
            T::Hash[
              [UpdateChecker::GitSource, String, T.nilable(Dependabot::Version)],
              LatestVersionFinder
            ]
          )
        end

        sig do
          params(
            source: UpdateChecker::GitSource,
            ref: String,
            minimum_version: T.nilable(Dependabot::Version),
            finder_builder: T.proc.returns(LatestVersionFinder)
          ).returns(LatestVersionFinder)
        end
        def source_finder(source, ref, minimum_version, &finder_builder)
          @source_finders[[source, ref, minimum_version]] ||= yield
        end

        sig do
          params(ref: String, reference_tag: String, version: Gem::Version)
            .returns(T.nilable(String))
        end
        def version_tag_for_current_ref(ref, reference_tag, version)
          version_tag_for_commit(full_commit_for(ref), reference_tag, version)
        end

        sig do
          params(ref: String, reference_tag: String, classification: RefClassifier)
            .returns(T.nilable(String))
        end
        def date_tag_for_current_ref(ref, reference_tag, classification)
          return ref if classification.date_tag?

          commit = full_commit_for(ref)
          tag_for_commit(commit, reference_tag) if commit
        end

        sig { params(commit: String, reference_tag: String).returns(T.nilable(String)) }
        def tag_for_commit(commit, reference_tag)
          matching_tags = git_metadata_fetcher.tags_for_upload_pack.filter_map do |tag|
            tag_name = tag_name_for_ref(tag.name, reference_tag)
            tag_name if tag.commit_sha == commit && date_tag_version(tag_name)
          end
          tags = matching_tags.select { |tag| comparable_tag_prefix(tag) == comparable_tag_prefix(reference_tag) }
          (tags.empty? ? matching_tags : tags).max_by { |tag| T.must(date_tag_version(tag)) }
        end

        sig do
          params(
            commit: T.nilable(String),
            reference_tag: String,
            version: Gem::Version
          ).returns(T.nilable(String))
        end
        def version_tag_for_commit(commit, reference_tag, version)
          return unless commit

          tag = git_metadata_fetcher.tags_for_upload_pack.find do |candidate|
            name = tag_name_for_ref(candidate.name, reference_tag)
            candidate.commit_sha == commit && tag_prefix(name) == tag_prefix(reference_tag) &&
              parsed_tag_version(name)&.segments == version.segments
          end
          tag && tag_name_for_ref(tag.name, reference_tag)
        end

        sig do
          params(
            commit: T.nilable(String),
            reference_tag: String,
            version_prefix: T.nilable(Gem::Version)
          ).returns(T.nilable(Gem::Version))
        end
        def version_for_commit(commit, reference_tag, version_prefix: nil)
          return unless commit

          versions = git_metadata_fetcher.tags_for_upload_pack.filter_map do |tag|
            name = tag_name_for_ref(tag.name, reference_tag)
            next unless tag.commit_sha == commit && tag_prefix(name) == tag_prefix(reference_tag)

            version = parsed_tag_version(name)
            next unless version
            next if version_prefix && (
              version.segments.length <= version_prefix.segments.length ||
                version.segments.first(version_prefix.segments.length) != version_prefix.segments
            )

            version
          end
          highest_matching_version(versions)
        end

        sig do
          params(tag: String, commit: T.nilable(String), allow_unresolved_alias: T::Boolean)
            .returns(T.nilable(Gem::Version))
        end
        def version_for_tag(tag, commit, allow_unresolved_alias: true)
          version = parsed_tag_version(tag)
          return unless version
          return version if version.segments.length >= 3 || version.prerelease?

          resolved = version_for_commit(commit, tag, version_prefix: version)
          return resolved if resolved && (allow_unresolved_alias || resolved.segments.length >= 3)

          version if allow_unresolved_alias
        end

        sig { params(tag: String).returns(T.nilable(Gem::Version)) }
        def version_prefix_for_alias(tag)
          version = parsed_tag_version(tag)
          version if version && version.segments.length < 3 && !version.prerelease?
        end

        sig { params(commit: T.nilable(String), reference_tag: String).returns(T.nilable(Gem::Version)) }
        def version_prefix_for_commit(commit, reference_tag)
          version = version_prefix_for_alias(reference_tag)
          return unless commit && version

          alias_tag = git_metadata_fetcher.tags_for_upload_pack.find do |tag|
            tag_name_for_ref(tag.name, reference_tag) == reference_tag
          end
          version if alias_tag&.commit_sha == commit
        end

        sig do
          params(
            tag: String,
            commit: T.nilable(String),
            target_version: T.nilable(Gem::Version),
            current_version: Gem::Version
          ).returns(T::Boolean)
        end
        def unresolved_alias_downgrade?(tag, commit, target_version, current_version)
          return false if target_version

          alias_version = version_prefix_for_commit(commit, tag)
          if alias_version
            version = version_for_commit(commit, tag, version_prefix: alias_version)
            alias_version = version if version && version_prefix_for_alias(version.to_s)
          end
          alias_version ? older_alias_prefix?(alias_version, current_version) : false
        end

        sig { params(tag_name: String, reference_tag: String).returns(String) }
        def tag_name_for_ref(tag_name, reference_tag)
          return tag_name unless reference_tag.start_with?("tags/")

          "tags/#{tag_name}"
        end

        sig { params(tag: String).returns(T.nilable(Gem::Version)) }
        def parsed_tag_version(tag)
          RefClassifier.parsed_tag_version(tag)
        end

        sig { params(release_tag: String, current_ref: String).returns(T.nilable(T::Boolean)) }
        def compare_date_tags(release_tag, current_ref)
          release_date = date_tag_version(release_tag)
          current_date = date_tag_version(current_ref)
          return unless release_date && current_date
          return true unless comparable_tag_prefix(release_tag) == comparable_tag_prefix(current_ref)

          release_date < current_date
        end

        sig do
          params(candidate_commit: String, current_ref: String, reference_tag: String)
            .returns(T.nilable(T::Boolean))
        end
        def compare_date_tagged_commits(candidate_commit, current_ref, reference_tag)
          return unless date_tag_version(reference_tag)

          candidate_sha = full_commit_for(candidate_commit)
          current_sha = full_commit_for(current_ref)
          return unless candidate_sha && current_sha

          candidate_date = latest_date_tag_version_for_commit(candidate_sha, reference_tag)
          current_date = latest_date_tag_version_for_commit(current_sha, reference_tag)
          return unless candidate_date && current_date

          candidate_date < current_date
        end

        sig { params(commit: String, reference_tag: String).returns(T.nilable(String)) }
        def latest_date_tag_version_for_commit(commit, reference_tag)
          versions = git_metadata_fetcher.tags_for_upload_pack.filter_map do |tag|
            tag_name = tag_name_for_ref(tag.name, reference_tag)
            next unless tag.commit_sha == commit &&
                        comparable_tag_prefix(tag_name) == comparable_tag_prefix(reference_tag)

            date_tag_version(tag_name)
          end
          versions.max
        end

        sig { params(tag: String).returns(T.nilable(String)) }
        def comparable_tag_prefix(tag)
          tag_prefix(tag)&.delete_prefix("tags/")
        end

        sig { params(tag: String).returns(T.nilable(String)) }
        def date_tag_version(tag)
          RefClassifier.date_tag_version(tag)
        end

        sig { params(tag: String).returns(T.nilable(String)) }
        def tag_prefix(tag)
          RefClassifier.tag_prefix(tag)
        end

        sig { params(ref: String).returns(T.nilable(String)) }
        def full_commit_for(ref)
          return ref if ref.length == 40

          matches = git_metadata_fetcher.refs_for_upload_pack.filter_map(&:commit_sha)
                                        .select { |sha| sha.start_with?(ref) }.uniq
          matches.first if matches.one?
        end

        sig { params(versions: T::Array[Gem::Version]).returns(T.nilable(Gem::Version)) }
        def highest_matching_version(versions)
          highest = versions.max
          return unless highest
          return highest if highest.segments.length >= 3

          matching = versions.select do |version|
            version.segments.length >= 3 &&
              version.segments.first(highest.segments.length) == highest.segments
          end
          matching.max || highest
        end

        private

        sig { returns(Dependabot::GitMetadataFetcher) }
        attr_reader :git_metadata_fetcher

        sig do
          returns(
            T::Hash[
              [UpdateChecker::GitSource, String, T.nilable(Dependabot::Version)],
              LatestVersionFinder
            ]
          )
        end
        attr_reader :source_finders

        sig { params(alias_version: Gem::Version, current_version: Gem::Version).returns(T::Boolean) }
        def older_alias_prefix?(alias_version, current_version)
          alias_version.segments.each_with_index do |segment, index|
            current_segment = current_version.segments[index]
            return false unless current_segment
            return false if current_version.prerelease? && index >= current_version.release.segments.length

            return segment < current_segment if segment != current_segment
          end

          false
        end
      end
    end
  end
end
