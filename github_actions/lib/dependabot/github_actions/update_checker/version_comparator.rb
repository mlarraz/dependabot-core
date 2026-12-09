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
          @ref_resolver = T.let(RefResolver.new(git_metadata_fetcher: git_metadata_fetcher), RefResolver)
          @ref_classifiers = T.let(
            {},
            T::Hash[[Dependabot::GitCommitChecker, T.nilable(String)], RefClassifier]
          )
        end

        sig { returns(RefResolver) }
        attr_reader :ref_resolver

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

          classification ||= ref_classifier(source_checker, ref: current_ref)
          date_downgrade = date_tag_downgrade(release, current_ref, classification)
          return date_downgrade unless date_downgrade.nil?

          current_version = version_for_current_ref(
            current_ref,
            release.tag,
            source_checker,
            classification: classification
          )
          current_version ? release_version_downgrade?(release, current_version) : false
        end

        sig do
          params(release: Dependabot::GitTagDetails, current_version: Gem::Version).returns(T::Boolean)
        end
        def release_version_downgrade?(release, current_version)
          target_version = ref_resolver.version_for_tag(
            release.tag,
            release.commit_sha,
            allow_unresolved_alias: false
          )
          return true if ref_resolver.unresolved_alias_downgrade?(
            release.tag,
            release.commit_sha,
            target_version,
            current_version
          )

          if target_version.nil? && !ref_resolver.parsed_tag_version(release.tag) &&
             !ref_resolver.date_tag_version(release.tag)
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

          date_downgrade = ref_resolver.compare_date_tagged_commits(commit, current_ref, reference_tag)
          return date_downgrade unless date_downgrade.nil?

          current_version = version_for_current_ref(
            current_ref,
            reference_tag,
            source_checker,
            classification: classification
          )
          return false unless current_version

          full_commit = ref_resolver.full_commit_for(commit)
          alias_prefix = ref_resolver.version_prefix_for_commit(full_commit, reference_tag)
          target_version = ref_resolver.version_for_commit(
            full_commit,
            reference_tag,
            version_prefix: alias_prefix
          )
          if alias_prefix && target_version && ref_resolver.version_prefix_for_alias(target_version.to_s)
            target_version = nil
          end
          return true if ref_resolver.unresolved_alias_downgrade?(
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
          return ref_resolver.version_for_commit(ref_resolver.full_commit_for(ref), release_tag) if classification.sha?

          tag = git_metadata_fetcher.tags_for_upload_pack.find do |candidate|
            ref_resolver.tag_name_for_ref(candidate.name, ref) == ref
          end
          return ref_resolver.version_for_tag(ref, tag.commit_sha) if tag
          return unless classification.version_or_date_tag?

          ref_resolver.version_for_tag(ref, source_checker.head_commit_for_local_branch(ref))
        end

        sig do
          params(
            ref: String,
            reference_tag: T.nilable(String),
            source_checker: Dependabot::GitCommitChecker,
            classification: T.nilable(RefClassifier)
          ).returns(T::Boolean)
        end
        def ref_has_version_tag?(ref, reference_tag, source_checker, classification: nil)
          classification ||= ref_classifier(source_checker, ref: ref)
          return false unless classification.sha? && reference_tag

          commit = ref_resolver.full_commit_for(ref)
          return false unless commit

          git_metadata_fetcher.tags_for_upload_pack.any? do |tag|
            tag_name = ref_resolver.tag_name_for_ref(tag.name, reference_tag)
            tag.commit_sha == commit &&
              ref_resolver.tag_prefix(tag_name) == ref_resolver.tag_prefix(reference_tag) &&
              (ref_resolver.parsed_tag_version(tag_name) || ref_resolver.date_tag_version(tag_name))
          end
        end

        sig { params(ref: String, other_ref: String).returns(T::Boolean) }
        def same_commit?(ref, other_ref)
          commit = ref_resolver.full_commit_for(ref)
          !!(commit && commit == ref_resolver.full_commit_for(other_ref))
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
          return false unless ref_resolver.full_commit_for(current_ref)
          return false if same_commit?(current_ref, updated_ref)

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
          !RefClassifier.date_tag_version(ref).nil?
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
          ref_resolver.date_tag_for_current_ref(ref, reference_tag, classification)
        end

        sig do
          params(source_checker: Dependabot::GitCommitChecker, ref: T.nilable(String))
            .returns(RefClassifier)
        end
        def ref_classifier(source_checker, ref: nil)
          ref ||= source_checker.dependency_source_details&.ref
          @ref_classifiers[[source_checker, ref]] ||= RefClassifier.new(ref: ref, source_checker: source_checker)
        end

        sig do
          params(ref: String, reference_tag: String, version: Gem::Version).returns(T.nilable(String))
        end
        def version_tag_for_current_ref(ref, reference_tag, version)
          ref_resolver.version_tag_for_current_ref(ref, reference_tag, version)
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            finder: LatestVersionFinder,
            latest_tag: T.nilable(Dependabot::GitTagDetails),
            classification: T.nilable(RefClassifier)
          ).returns(T.nilable(Dependabot::GitTagDetails))
        end
        def latest_date_tag_for_unpinned_sha(source_checker, finder, latest_tag, classification: nil)
          current_ref = source_checker.dependency_source_details&.ref
          classification ||= ref_classifier(source_checker, ref: current_ref)
          return unless classification.sha? && date_tag?(latest_tag&.tag.to_s)

          selected = finder.latest_date_tag_respecting_cooldown
          return unless selected && date_tag_update_allowed?(source_checker, selected, current_ref, classification)

          selected
        end

        sig do
          params(source_checker: Dependabot::GitCommitChecker, tag: Dependabot::GitTagDetails)
            .returns(T.nilable(String))
        end
        def latest_date_tag_commit(source_checker, tag)
          matching_current_ref(source_checker, tag) || tag.commit_sha
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            finder: LatestVersionFinder,
            classification: RefClassifier,
            fallback: T.proc.returns(T.nilable(String))
          ).returns(T.nilable(String))
        end
        def latest_commit_sha(source_checker, finder, classification:, fallback:)
          latest_tag = finder.latest_version_tag
          return unless latest_tag

          latest = finder.latest_release_version unless source_checker.local_tag_for_pinned_sha
          if latest.is_a?(String)
            return latest_commit_for_unpinned_sha(source_checker, finder, classification, latest_tag, latest)
          end

          pinned_tag = finder.latest_version_tag_respecting_cooldown
          return if finder.version_without_release_tag?(pinned_tag)

          return if pinned_tag && downgrade?(pinned_tag, nil, source_checker, classification: classification)

          commit_sha = pinned_tag&.commit_sha
          return commit_sha if commit_sha.is_a?(String) && tag_resolvable_sha?(
            source_checker,
            pinned_tag,
            classification: classification
          )

          fallback.call
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            tag: T.nilable(Dependabot::GitTagDetails),
            classification: T.nilable(RefClassifier)
          ).returns(T::Boolean)
        end
        def tag_resolvable_sha?(source_checker, tag, classification: nil)
          return true if source_checker.local_tag_for_pinned_sha

          ref = source_checker.dependency_source_details&.ref
          classification ||= ref_classifier(source_checker, ref: ref)
          !!(ref && tag && (
            ref_has_version_tag?(ref, tag.tag, source_checker, classification: classification) ||
              version_for_current_ref(ref, tag.tag, source_checker, classification: classification)
          ))
        end

        sig do
          params(source_checker: Dependabot::GitCommitChecker, tag: Dependabot::GitTagDetails)
            .returns(T.nilable(String))
        end
        def matching_current_ref(source_checker, tag)
          commit = tag.commit_sha
          ref = source_checker.dependency_source_details&.ref
          ref if commit && ref && same_commit?(ref, commit)
        end

        private

        sig { returns(Dependabot::GitMetadataFetcher) }
        attr_reader :git_metadata_fetcher

        sig { returns(T::Hash[[Dependabot::GitCommitChecker, T.nilable(String)], RefClassifier]) }
        attr_reader :ref_classifiers

        sig { params(ref: String, reference_tag: String).returns(T::Boolean) }
        def sha_candidate?(ref, reference_tag)
          matching_tag = git_metadata_fetcher.tags_for_upload_pack.find do |tag|
            ref_resolver.tag_name_for_ref(tag.name, reference_tag) == ref
          end
          return false if matching_tag && RefClassifier.tag_version?(matching_tag.name)

          RefClassifier.sha_syntax?(ref)
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            selected: Dependabot::GitTagDetails,
            current_ref: T.nilable(String),
            classification: RefClassifier
          ).returns(T::Boolean)
        end
        def date_tag_update_allowed?(source_checker, selected, current_ref, classification)
          return false unless selected.commit_sha &&
                              tag_resolvable_sha?(source_checker, selected, classification: classification)
          return true if matching_current_ref(source_checker, selected)

          !downgrade?(selected, current_ref, source_checker, classification: classification)
        end

        sig do
          params(
            release: Dependabot::GitTagDetails,
            current_ref: String,
            classification: RefClassifier
          ).returns(T.nilable(T::Boolean))
        end
        def date_tag_downgrade(release, current_ref, classification)
          return ref_resolver.compare_date_tags(release.tag, current_ref) if classification.date_tag?

          commit = release.commit_sha
          return unless classification.sha? && commit

          ref_resolver.compare_date_tagged_commits(commit, current_ref, release.tag)
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            finder: LatestVersionFinder,
            classification: RefClassifier,
            latest_tag: Dependabot::GitTagDetails,
            latest: String
          ).returns(T.nilable(String))
        end
        def latest_commit_for_unpinned_sha(source_checker, finder, classification, latest_tag, latest)
          selected = latest_date_tag_for_unpinned_sha(
            source_checker,
            finder,
            latest_tag,
            classification: classification
          )
          return latest_date_tag_commit(source_checker, selected) if selected
          return if downgrade_commit?(latest, latest_tag.tag, source_checker, classification: classification)

          latest
        end
      end
    end
  end
end
