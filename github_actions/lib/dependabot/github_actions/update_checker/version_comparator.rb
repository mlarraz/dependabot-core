# typed: strong
# frozen_string_literal: true

require "dependabot/github_actions/update_checker"

module Dependabot
  module GithubActions
    class UpdateChecker
      class VersionComparator
        extend T::Sig

        sig { params(git_metadata_fetcher: Dependabot::GitMetadataFetcher).void }
        def initialize(git_metadata_fetcher:)
          @git_metadata_fetcher = git_metadata_fetcher
          @ref_classifiers = T.let(
            {},
            T::Hash[[Dependabot::GitCommitChecker, T.nilable(String)], RefClassifier]
          )
          @tag_ref_resolver = T.let(
            TagRefResolver.new(git_metadata_fetcher: git_metadata_fetcher),
            TagRefResolver
          )
        end

        sig do
          params(
            release: Dependabot::GitTagDetails,
            current_ref: T.nilable(String),
            source_checker: Dependabot::GitCommitChecker,
            classification: T.nilable(RefClassifier)
          ).returns(T::Boolean)
        end
        def downgrade?(release, current_ref, source_checker, classification: nil)
          current_ref ||= source_checker.dependency_source_details&.ref
          return false unless current_ref

          current_ref_classification = classification || ref_classifier(source_checker, ref: current_ref)
          date_tag_downgrade = date_tag_downgrade(release, current_ref, current_ref_classification)
          return date_tag_downgrade unless date_tag_downgrade.nil?

          current_version = version_for_current_ref(
            current_ref,
            release.tag,
            source_checker,
            classification: current_ref_classification
          )
          return false unless current_version

          release_version_downgrade?(release, current_version)
        end

        sig do
          params(
            release: Dependabot::GitTagDetails,
            current_version: Gem::Version
          ).returns(T::Boolean)
        end
        def release_version_downgrade?(release, current_version)
          target_version = tag_ref_resolver.version_for_tag(
            release.tag,
            release.commit_sha,
            allow_unresolved_alias: false
          )
          return true if tag_ref_resolver.unresolved_alias_downgrade?(
            release.tag,
            release.commit_sha,
            target_version,
            current_version
          )

          if target_version.nil? && !parsed_tag_version(release.tag) && !date_tag_version(release.tag)
            target_version = release.version
          end

          !!(target_version && target_version < current_version)
        end

        sig do
          params(
            commit: String,
            reference_tag: String,
            source_checker: Dependabot::GitCommitChecker,
            classification: T.nilable(RefClassifier)
          ).returns(T::Boolean)
        end
        def downgrade_commit?(commit, reference_tag, source_checker, classification: nil)
          current_ref = source_checker.dependency_source_details&.ref
          return false unless current_ref

          date_tag_downgrade = compare_date_tagged_commits(commit, current_ref, reference_tag)
          return date_tag_downgrade unless date_tag_downgrade.nil?

          current_version = version_for_current_ref(
            current_ref,
            reference_tag,
            source_checker,
            classification: classification
          )
          return false unless current_version

          full_commit = full_commit_for(commit)
          alias_prefix = tag_ref_resolver.version_prefix_for_commit(full_commit, reference_tag)
          target_version = tag_ref_resolver.version_for_commit(
            full_commit,
            reference_tag,
            version_prefix: alias_prefix
          )
          if alias_prefix && target_version && tag_ref_resolver.version_prefix_for_alias(target_version.to_s)
            target_version = nil
          end
          return true if tag_ref_resolver.unresolved_alias_downgrade?(
            reference_tag,
            full_commit,
            target_version,
            current_version
          )

          !!(target_version && target_version < current_version)
        end

        sig do
          params(
            ref: String,
            release_tag: String,
            source_checker: Dependabot::GitCommitChecker,
            classification: T.nilable(RefClassifier)
          ).returns(T.nilable(Gem::Version))
        end
        def version_for_current_ref(ref, release_tag, source_checker, classification: nil)
          classification ||= ref_classifier(source_checker, ref: ref)
          return tag_ref_resolver.version_for_commit(full_commit_for(ref), release_tag) if classification.sha?

          tag = git_metadata_fetcher.tags_for_upload_pack.find do |candidate|
            tag_name_for_ref(candidate.name, ref) == ref
          end
          return tag_ref_resolver.version_for_tag(ref, tag.commit_sha) if tag

          return unless classification.version_or_date_tag?

          tag_ref_resolver.version_for_tag(ref, source_checker.head_commit_for_local_branch(ref))
        end

        sig do
          params(
            ref: String,
            reference_tag: T.nilable(String),
            source_checker: Dependabot::GitCommitChecker,
            classification: T.nilable(RefClassifier)
          )
            .returns(T::Boolean)
        end
        def ref_has_version_tag?(ref, reference_tag, source_checker, classification: nil)
          classification ||= ref_classifier(source_checker, ref: ref)
          return false unless classification.sha?
          return false unless reference_tag

          commit = full_commit_for(ref)
          return false unless commit

          git_metadata_fetcher.tags_for_upload_pack.any? do |tag|
            tag_name = tag_name_for_ref(tag.name, reference_tag)
            tag.commit_sha == commit &&
              tag_prefix(tag_name) == tag_prefix(reference_tag) &&
              (parsed_tag_version(tag_name) || date_tag_version(tag_name))
          end
        end

        sig { params(ref: String, other_ref: String).returns(T::Boolean) }
        def same_commit?(ref, other_ref)
          commit = full_commit_for(ref)
          !!(commit && commit == full_commit_for(other_ref))
        end

        sig do
          params(
            current_ref: String,
            updated_ref: String,
            source_checker: Dependabot::GitCommitChecker,
            finder: LatestVersionFinder,
            classification: T.nilable(RefClassifier)
          ).returns(T.nilable(T::Boolean))
        end
        def sha_update_relevance(current_ref, updated_ref, source_checker, finder, classification: nil)
          classification ||= ref_classifier(source_checker, ref: current_ref)
          return unless classification.sha? && sha_candidate?(updated_ref, current_ref)

          unless full_commit_for(current_ref)
            return false unless git_metadata_fetcher.tags_for_upload_pack.any? do |tag|
              tag_name_for_ref(tag.name, current_ref) == current_ref
            end

            return
          end

          return false if same_commit?(current_ref, updated_ref)
          return unless classification.sha?

          ref_has_version_tag?(
            current_ref,
            finder.latest_version_tag&.tag,
            source_checker,
            classification: classification
          )
        end

        sig do
          params(
            current_ref: T.nilable(String),
            updated_ref: T.nilable(String),
            source_checker: Dependabot::GitCommitChecker,
            finder: LatestVersionFinder,
            pin_to_sha: T::Boolean,
            classification: T.nilable(RefClassifier)
          ).returns(T::Boolean)
        end
        def ref_update_relevance(current_ref, updated_ref, source_checker, finder, pin_to_sha, classification: nil)
          return false unless current_ref && updated_ref

          classification ||= ref_classifier(source_checker, ref: current_ref)

          sha_update = sha_update_relevance(
            current_ref,
            updated_ref,
            source_checker,
            finder,
            classification: classification
          )
          return sha_update unless sha_update.nil?
          return false unless pin_to_sha && classification.version_or_date_tag? &&
                              !Dependabot::GithubActions::Version.path_based?(current_ref)

          sha_candidate?(updated_ref, current_ref)
        end

        sig { params(ref: String).returns(T::Boolean) }
        def date_tag?(ref)
          !date_tag_version(ref).nil?
        end

        sig do
          params(
            ref: String,
            reference_tag: String,
            source_checker: Dependabot::GitCommitChecker,
            classification: T.nilable(RefClassifier)
          ).returns(T.nilable(String))
        end
        def date_tag_for_current_ref(ref, reference_tag, source_checker, classification: nil)
          classification ||= ref_classifier(source_checker, ref: ref)
          @tag_ref_resolver.date_tag_for_ref(ref, reference_tag, classification)
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            ref: T.nilable(String)
          ).returns(RefClassifier)
        end
        def ref_classifier(source_checker, ref: nil)
          ref ||= source_checker.dependency_source_details&.ref
          @ref_classifiers[[source_checker, ref]] ||= RefClassifier.new(
            ref: ref,
            source_checker: source_checker
          )
        end

        sig do
          params(ref: String, reference_tag: String, version: Gem::Version)
            .returns(T.nilable(String))
        end
        def version_tag_for_current_ref(ref, reference_tag, version)
          @tag_ref_resolver.version_tag_for_commit(full_commit_for(ref), reference_tag, version)
        end

        private

        sig do
          params(
            release: Dependabot::GitTagDetails,
            current_ref: String,
            classification: RefClassifier
          ).returns(T.nilable(T::Boolean))
        end
        def date_tag_downgrade(release, current_ref, classification)
          return compare_date_tags(release.tag, current_ref) if classification.date_tag?

          release_commit_sha = release.commit_sha
          return unless classification.sha? && release_commit_sha

          compare_date_tagged_commits(release_commit_sha, current_ref, release.tag)
        end

        sig { returns(Dependabot::GitMetadataFetcher) }
        attr_reader :git_metadata_fetcher

        sig { returns(TagRefResolver) }
        attr_reader :tag_ref_resolver

        sig do
          returns(T::Hash[[Dependabot::GitCommitChecker, T.nilable(String)], RefClassifier])
        end
        attr_reader :ref_classifiers

        sig { params(ref: String, reference_tag: String).returns(T::Boolean) }
        def sha_candidate?(ref, reference_tag)
          matching_tag = git_metadata_fetcher.tags_for_upload_pack.find do |tag|
            tag_name_for_ref(tag.name, reference_tag) == ref
          end
          return false if matching_tag && RefClassifier.tag_version?(matching_tag.name)

          RefClassifier.sha_syntax?(ref)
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
          params(
            candidate_commit: String,
            current_ref: String,
            reference_tag: String
          ).returns(T.nilable(T::Boolean))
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
      end
    end
  end
end
