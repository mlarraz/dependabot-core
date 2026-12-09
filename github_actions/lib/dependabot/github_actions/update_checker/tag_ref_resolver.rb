# typed: strict
# frozen_string_literal: true

require "sorbet-runtime"

require "dependabot/git_commit_checker"
require "dependabot/github_actions/update_checker"

module Dependabot
  module GithubActions
    class UpdateChecker
      class TagRefResolver
        extend T::Sig

        sig { params(git_metadata_fetcher: Dependabot::GitMetadataFetcher).void }
        def initialize(git_metadata_fetcher:)
          @git_metadata_fetcher = git_metadata_fetcher
        end

        sig { params(commit: String, reference_tag: String).returns(T.nilable(String)) }
        def tag_for_commit(commit, reference_tag)
          matching_tags = @git_metadata_fetcher.tags_for_upload_pack.filter_map do |tag|
            tag_name = tag_name_for_ref(tag.name, reference_tag)
            next unless tag.commit_sha == commit && RefClassifier.date_tag_version(tag_name)

            tag_name
          end
          return if matching_tags.empty?

          same_prefix_tags = matching_tags.select do |tag_name|
            comparable_tag_prefix(tag_name) == comparable_tag_prefix(reference_tag)
          end
          candidates = same_prefix_tags.empty? ? matching_tags : same_prefix_tags
          candidates.max_by { |tag_name| T.must(date_tag_version(tag_name)) }
        end

        sig do
          params(
            ref: String,
            reference_tag: String,
            ref_classifier: RefClassifier
          ).returns(T.nilable(String))
        end
        def date_tag_for_ref(ref, reference_tag, ref_classifier)
          return ref if ref_classifier.date_tag?

          commit = full_commit_for(ref)
          return unless commit

          tag_for_commit(commit, reference_tag)
        end

        sig do
          params(commit: T.nilable(String), reference_tag: String, version: Gem::Version)
            .returns(T.nilable(String))
        end
        def version_tag_for_commit(commit, reference_tag, version)
          return unless commit

          tag = @git_metadata_fetcher.tags_for_upload_pack.find do |candidate|
            tag_name = tag_name_for_ref(candidate.name, reference_tag)
            candidate.commit_sha == commit &&
              tag_prefix(tag_name) == tag_prefix(reference_tag) &&
              RefClassifier.parsed_tag_version(tag_name)&.segments == version.segments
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

          versions = @git_metadata_fetcher.tags_for_upload_pack.filter_map do |tag|
            tag_name = tag_name_for_ref(tag.name, reference_tag)
            next unless tag.commit_sha == commit && tag_prefix(tag_name) == tag_prefix(reference_tag)

            version = parsed_tag_version(tag_name)
            next unless version
            if version_prefix &&
               (version.segments.length <= version_prefix.segments.length ||
                version.segments.first(version_prefix.segments.length) != version_prefix.segments)
              next
            end

            version
          end
          highest_matching_version(versions)
        end

        sig do
          params(
            tag: String,
            commit: T.nilable(String),
            allow_unresolved_alias: T::Boolean
          ).returns(T.nilable(Gem::Version))
        end
        def version_for_tag(tag, commit, allow_unresolved_alias: true)
          version = parsed_tag_version(tag)
          return unless version
          return version if version.segments.length >= 3 || version.prerelease?

          resolved_version = version_for_commit(commit, tag, version_prefix: version)
          if resolved_version && (allow_unresolved_alias || resolved_version.segments.length >= 3)
            return resolved_version
          end

          version if allow_unresolved_alias
        end

        sig { params(tag: String).returns(T.nilable(Gem::Version)) }
        def version_prefix_for_alias(tag)
          version = parsed_tag_version(tag)
          return unless version && version.segments.length < 3 && !version.prerelease?

          version
        end

        sig { params(commit: T.nilable(String), reference_tag: String).returns(T.nilable(Gem::Version)) }
        def version_prefix_for_commit(commit, reference_tag)
          version = version_prefix_for_alias(reference_tag)
          return unless commit && version

          alias_ref = @git_metadata_fetcher.tags_for_upload_pack.find do |tag|
            tag_name_for_ref(tag.name, reference_tag) == reference_tag
          end
          version if alias_ref&.commit_sha == commit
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
            resolved_version = version_for_commit(commit, tag, version_prefix: alias_version)
            alias_version = resolved_version if resolved_version && version_prefix_for_alias(resolved_version.to_s)
          end
          alias_version ? older_alias_prefix?(alias_version, current_version) : false
        end

        private

        sig { params(tag: String).returns(T.nilable(String)) }
        def date_tag_version(tag)
          RefClassifier.date_tag_version(tag)
        end

        sig { params(tag_name: String, reference_tag: String).returns(String) }
        def tag_name_for_ref(tag_name, reference_tag)
          return tag_name unless reference_tag.start_with?("tags/")

          "tags/#{tag_name}"
        end

        sig { params(tag: String).returns(T.nilable(String)) }
        def comparable_tag_prefix(tag)
          RefClassifier.tag_prefix(tag)&.delete_prefix("tags/")
        end

        sig { params(tag: String).returns(T.nilable(Dependabot::GithubActions::Version)) }
        def parsed_tag_version(tag)
          RefClassifier.parsed_tag_version(tag)
        end

        sig { params(tag: String).returns(T.nilable(String)) }
        def tag_prefix(tag)
          RefClassifier.tag_prefix(tag)
        end

        sig { params(ref: String).returns(T.nilable(String)) }
        def full_commit_for(ref)
          return ref if ref.length == 40

          commits = @git_metadata_fetcher.refs_for_upload_pack.filter_map(&:commit_sha)
          matches = commits.select { |sha| sha.start_with?(ref) }.uniq
          matches.first if matches.one?
        end

        sig { params(versions: T::Array[Gem::Version]).returns(T.nilable(Gem::Version)) }
        def highest_matching_version(versions)
          highest_version = versions.max
          return unless highest_version
          return highest_version if highest_version.segments.length >= 3

          concrete_versions_for_prefix = versions.select do |version|
            version.segments.length >= 3 &&
              version.segments.first(highest_version.segments.length) == highest_version.segments
          end
          concrete_versions_for_prefix.max || highest_version
        end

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
