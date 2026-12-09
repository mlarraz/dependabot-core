# typed: true
# frozen_string_literal: true

require "spec_helper"
require "dependabot/python/requirement"
require "dependabot/dependency"
require "dependabot/dependency_file"
require "dependabot/python/update_checker/pip_version_resolver"
require_relative "shared_examples_for_pip_pyproject_reads"

RSpec.describe Dependabot::Python::UpdateChecker::PipVersionResolver do
  before do
    stub_request(:get, pypi_url).to_return(status: 200, body: pypi_response)
  end

  let(:pypi_url) { "https://pypi.org/simple/luigi/" }
  let(:pypi_response) { fixture("pypi", "pypi_simple_response.html") }
  let(:resolver) do
    described_class.new(
      dependency: dependency,
      dependency_files: dependency_files,
      credentials: credentials,
      ignored_versions: ignored_versions,
      security_advisories: security_advisories
    )
  end
  let(:credentials) do
    [Dependabot::Credential.new(
      {
        "type" => "git_source",
        "host" => "github.com",
        "username" => "x-access-token",
        "password" => "token"
      }
    )]
  end
  let(:ignored_versions) { [] }
  let(:security_advisories) { [] }
  let(:dependency_files) { [requirements_file, python_version_file] }
  let(:requirements_file) do
    Dependabot::DependencyFile.new(
      name: "requirements.txt",
      content: fixture("requirements", requirements_fixture_name)
    )
  end
  let(:requirements_fixture_name) { "version_specified.txt" }
  let(:python_version_file) do
    Dependabot::DependencyFile.new(
      name: ".python-version",
      content: python_version_content
    )
  end
  let(:python_version_content) { "3.11.0\n" }
  let(:pypi_response) { fixture("pypi", "pypi_simple_response_django.html") }
  let(:pypi_url) { "https://pypi.org/simple/django/" }
  let(:dependency) do
    Dependabot::Dependency.new(
      name: dependency_name,
      version: dependency_version,
      requirements: dependency_requirements,
      package_manager: "pip"
    )
  end
  let(:dependency_name) { "django" }
  let(:dependency_version) { "1.2.4" }
  let(:dependency_requirements) do
    [{
      file: "requirements.txt",
      requirement: "==1.2.4",
      groups: [],
      source: nil
    }]
  end

  it_behaves_like "a pip resolver reading pyproject constraints"

  describe "#latest_resolvable_version" do
    subject(:latest_resolvable_version) { resolver.latest_resolvable_version }

    context "with no indication of the Python version" do
      let(:dependency_files) { [requirements_file] }

      it { is_expected.to eq(Gem::Version.new("3.2.4")) }
    end

    context "with a .python-version file" do
      let(:dependency_files) { [requirements_file, python_version_file] }
      let(:python_version_content) { "3.11.0\n" }

      it { is_expected.to eq(Gem::Version.new("3.2.4")) }

      context "when the version is set to the oldest version of python supported by Dependabot" do
        let(:python_version_content) { "3.10.0\n" }

        it { is_expected.to eq(Gem::Version.new("3.2.4")) }
      end

      context "when the version is set to a python version no longer supported by Dependabot" do
        let(:python_version_content) { "3.9.0\n" }

        it "raises a helpful error" do
          expect { latest_resolvable_version }.to raise_error(Dependabot::ToolVersionNotSupported) do |err|
            expect(err.message).to start_with(
              "Dependabot detected the following Python requirement for your project: '3.9.0'."
            )
          end
        end
      end
    end
  end

  describe "#latest_resolvable_version with pins declared in a constraints file" do
    subject(:latest_resolvable_version) { resolver.latest_resolvable_version }

    let(:dependency_files) { [constraints_file, python_version_file] }
    let(:constraints_file) do
      Dependabot::DependencyFile.new(
        name: "constraints.txt",
        content: constraints_content
      )
    end
    let(:constraints_content) do
      <<~TXT
        # pinned by pip-compile
        django==1.2.4
        requests==2.31.0  # pinned requirement
        -c other-constraints.txt
        idna>=2
      TXT
    end
    let(:dependency_requirements) do
      [{ file: "constraints.txt", requirement: "==1.2.4", groups: [], source: nil }]
    end
    let(:requires_dist) { ["django==1.2.4", "idna>=2.5"] }
    let(:pin_formats) do
      {
        "requests==2.31.0 --hash=sha256:abc" => "2.31.0",
        "requests==2.31.0 --hash sha256:abc" => "2.31.0",
        "requests==2.31.0 --no-binary requests" => "2.31.0",
        "requests==2.31.0 --only-binary=:all:" => "2.31.0",
        "requests==2.31.0; python_version >= '3.10' --no-binary requests" => "2.31.0",
        "requests==2.31.0 \\\n  --hash=sha256:abc \\\n  --hash=sha256:def" => "2.31.0",
        "requests \\\n  ==2.31.0" => "2.31.0",
        "requests==2.\\\n31.0" => "2.31.0",
        "requests==2.31.0 \\\r\n  --hash=sha256:abc" => "2.31.0",
        "requests (==2.31.0)" => "2.31.0",
        "requests ( == 2.31.0 )" => "2.31.0",
        "requests===2.31.0" => "2.31.0",
        "requests ( === 2.31.0 ) --hash=sha256:abc" => "2.31.0",
        "requests===2.31.0 \\\n  --hash=sha256:abc" => "2.31.0",
        "requests===2.31.0-legacy" => "2.31.0-legacy",
        "requests===legacy/build?revision=1" => "legacy/build?revision=1",
        "requests==2.31.0, <=3.0.0" => "2.31.0",
        "requests<=3.0.0,==2.31.0" => "2.31.0",
        "requests==0!2.31.0" => "0!2.31.0",
        "requests==2.31.0+local_build" => "2.31.0+local_build",
        "requests==2.31.0; python_version >= '3.10' --hash=sha256:abc" => "2.31.0",
        "# comment ending in a backslash \\\nrequests==2.31.0" => "2.31.0"
      }
    end

    before do
      stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/")
        .to_return(status: 200, body: { info: { requires_dist: requires_dist } }.to_json)
    end

    it "blocks candidates that conflict with an exact pin in the same constraints file" do
      expect(latest_resolvable_version).to be_nil
    end

    context "when the constraints file declares an extra index" do
      let(:constraints_content) do
        <<~TXT
          django==1.2.4
          --extra-index-url https://private.example/simple/
          requests==2.31.0
        TXT
      end

      before do
        stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/").to_return(status: 404)
        stub_request(:get, "https://private.example/pypi/requests/2.31.0/json/")
          .to_return(status: 200, body: { info: { requires_dist: ["django<2"] } }.to_json)
        stub_request(:get, "https://private.example/simple/django/").to_return(status: 404)
      end

      it "uses the extra index when checking peer-pin metadata" do
        expect(latest_resolvable_version).to be_nil
        expect(a_request(:get, "https://private.example/pypi/requests/2.31.0/json/")).to have_been_made
      end
    end

    context "when a nested constraints file inherits an index from its parent" do
      let(:dependency_files) do
        [
          Dependabot::DependencyFile.new(
            name: "constraints.txt",
            content: "--extra-index-url https://private.example/simple/\n-c nested/pins.txt\n"
          ),
          Dependabot::DependencyFile.new(
            name: "nested/pins.txt",
            content: "requests==2.31.0\ndjango==1.2.4\n"
          ),
          python_version_file
        ]
      end
      let(:dependency_requirements) do
        [{ file: "nested/pins.txt", requirement: "==1.2.4", groups: [], source: nil }]
      end

      before do
        stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/").to_return(status: 404)
        stub_request(:get, "https://private.example/pypi/requests/2.31.0/json/")
          .to_return(status: 200, body: { info: { requires_dist: ["django<2"] } }.to_json)
      end

      it "includes the parent index when checking peer-pin metadata" do
        expect(latest_resolvable_version).to be_nil
        expect(a_request(:get, "https://private.example/pypi/requests/2.31.0/json/")).to have_been_made
      end
    end

    context "when a constraints index has an unresolved environment variable" do
      let(:constraints_content) do
        "--extra-index-url https://${PRIVATE_INDEX}/simple/\ndjango==1.2.4\nrequests==2.31.0\n"
      end

      it "allows normal and security updates when metadata registry discovery fails" do
        allow(Dependabot.logger).to receive(:warn).and_call_original

        expect(latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
        security_resolver = described_class.new(
          dependency: dependency,
          dependency_files: dependency_files,
          credentials: credentials,
          ignored_versions: ignored_versions,
          security_advisories: [
            Dependabot::SecurityAdvisory.new(
              dependency_name: dependency_name,
              package_manager: "pip",
              vulnerable_versions: [Dependabot::Python::Requirement.new("<= 2.1.0")]
            )
          ]
        )

        expect(security_resolver.lowest_resolvable_security_fix_version).to eq(Gem::Version.new("2.1.1"))
        expect(Dependabot.logger).to have_received(:warn)
          .with("Unable to resolve python dependency metadata registries").at_least(:once)
      end
    end

    it "checks each supported pin format before accepting an incompatible update", :aggregate_failures do
      pin_formats.each do |pin, version|
        constraints_file.content = "django==1.2.4\n#{pin}\n"
        stub_request(:get, "https://pypi.org/pypi/requests/#{URI.encode_www_form_component(version)}/json/")
          .to_return(status: 200, body: { info: { requires_dist: requires_dist } }.to_json)
        pin_resolver = described_class.new(
          dependency: dependency,
          dependency_files: dependency_files,
          credentials: credentials,
          ignored_versions: ignored_versions,
          security_advisories: security_advisories
        )

        expect(pin_resolver.latest_resolvable_version).to be_nil, "Expected #{pin.inspect} to block the update"
      end
    end

    it "does not request metadata for wildcard, invalid version, or lower-bound constraints" do
      ["requests==2.31.*", "requests==2.31.0-legacy", "requests>=2.31.0"].each do |pin|
        constraints_file.content = "django==1.2.4\n#{pin}\n"
        pin_resolver = described_class.new(
          dependency: dependency,
          dependency_files: dependency_files,
          credentials: credentials,
          ignored_versions: ignored_versions,
          security_advisories: security_advisories
        )

        expect(pin_resolver.latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
      end
      expect(a_request(:get, %r{https://pypi.org/pypi/requests/})).not_to have_been_made
    end

    it "allows updates when constraints-only pin metadata is malformed, parsing it once across resolvers" do
      stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/").to_return(status: 200, body: "<html>")
      allow(described_class).to receive(:metadata_from).and_call_original
      other_resolver = described_class.new(
        dependency: dependency,
        dependency_files: dependency_files,
        credentials: credentials,
        ignored_versions: ignored_versions,
        security_advisories: security_advisories
      )

      expect(latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
      expect(other_resolver.latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
      expect(described_class).to have_received(:metadata_from).once
    end

    it "does not let a comment line join a continued pin to the next pin" do
      constraints_file.content = "django==1.2.4\nidna==2.0 \\\n# a comment\nrequests==2.31.0\n"
      stub_request(:get, "https://pypi.org/pypi/idna/2.0/json/")
        .to_return(status: 200, body: { info: { requires_dist: [] } }.to_json)

      expect(latest_resolvable_version).to be_nil
    end

    it "shares parsed metadata between resolvers but applies each target's requirements" do
      allow(described_class).to receive(:metadata_from).and_call_original
      constraints_file.content = "requests==2.31.0\n"
      version_finder = instance_double(
        Dependabot::Python::UpdateChecker::LatestVersionFinder,
        latest_version: Dependabot::Python::Version.new("3.2.4")
      )
      allow(Dependabot::Python::UpdateChecker::LatestVersionFinder).to receive(:new).and_return(version_finder)
      stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/")
        .to_return(status: 200, body: { info: { requires_dist: ["django==1.2.4", "idna>=1"] } }.to_json)
      other_dependency = Dependabot::Dependency.new(
        name: "idna",
        version: "1.2.4",
        requirements: dependency_requirements,
        package_manager: "pip"
      )
      other_resolver = described_class.new(
        dependency: other_dependency,
        dependency_files: dependency_files,
        credentials: credentials,
        ignored_versions: ignored_versions,
        security_advisories: security_advisories
      )

      expect(latest_resolvable_version).to be_nil
      expect(other_resolver.latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
      expect(a_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/")).to have_been_made.once
      expect(described_class).to have_received(:metadata_from).once
    end

    context "when pins are declared in a constraints file referenced by another constraints file" do
      let(:dependency_files) { [requirements_file, constraints_file, pins_file, python_version_file] }
      let(:requirements_file) do
        Dependabot::DependencyFile.new(name: "requirements.txt", content: "-c constraints.txt\nidna\n")
      end
      let(:constraints_file) do
        Dependabot::DependencyFile.new(name: "constraints.txt", content: "-c pins.txt\n")
      end
      let(:pins_file) do
        Dependabot::DependencyFile.new(name: "pins.txt", content: "django==1.2.4\nrequests==2.31.0\n")
      end
      let(:dependency_requirements) do
        [{ file: "pins.txt", requirement: "==1.2.4", groups: [], source: nil }]
      end

      it { is_expected.to be_nil }

      context "when the constraints files reference each other" do
        let(:pins_file) do
          Dependabot::DependencyFile.new(
            name: "pins.txt",
            content: "-c constraints.txt\ndjango==1.2.4\nrequests==2.31.0\n"
          )
        end

        it { is_expected.to be_nil }
      end

      context "when the nested pin allows the candidate" do
        let(:requires_dist) { ["django>=1.2"] }

        it { is_expected.to eq(Gem::Version.new("3.2.4")) }
      end
    end

    context "when constraints are referenced from a root requirements file without a pyproject" do
      let(:dependency_files) do
        [
          Dependabot::DependencyFile.new(name: "requirements.txt", content: requirements_content),
          Dependabot::DependencyFile.new(name: "constraints.txt", content: constraints_file_content),
          Dependabot::DependencyFile.new(name: "nested/pins.txt", content: "requests==2.31.0\ndjango==1.2.4\n"),
          python_version_file
        ]
      end
      let(:dependency_requirements) do
        [{ file: "nested/pins.txt", requirement: "==1.2.4", groups: [], source: nil }]
      end
      let(:requirements_content) { "-c constraints.txt\n" }
      let(:constraints_file_content) { "-c nested/pins.txt\n" }

      it "checks peer pins from the nested file" do
        expect(latest_resolvable_version).to be_nil
      end

      context "with a direct reference to the nested file" do
        let(:requirements_content) { "-c nested/pins.txt\n" }
        let(:dependency_files) do
          [
            Dependabot::DependencyFile.new(name: "requirements.txt", content: requirements_content),
            Dependabot::DependencyFile.new(name: "nested/pins.txt", content: "requests==2.31.0\ndjango==1.2.4\n"),
            python_version_file
          ]
        end

        it "checks peer pins from the directly referenced file" do
          expect(latest_resolvable_version).to be_nil
        end
      end

      context "when a root requirements file references unrelated nested pins" do
        let(:dependency_files) do
          [
            Dependabot::DependencyFile.new(name: "requirements.txt", content: "-c other/pins.txt\n"),
            Dependabot::DependencyFile.new(name: "other/pins.txt", content: "requests==2.31.0\n"),
            Dependabot::DependencyFile.new(name: "nested/requirements.in", content: "django==1.2.4\n"),
            python_version_file
          ]
        end
        let(:dependency_requirements) do
          [{ file: "nested/requirements.in", requirement: "==1.2.4", groups: [], source: nil }]
        end
        let(:requires_dist) { ["django<2"] }

        it "does not apply constraints from unrelated requirements roots" do
          expect(latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
        end
      end

      context "when an included requirements file declares nested constraints" do
        let(:dependency_files) do
          [
            Dependabot::DependencyFile.new(name: "requirements.txt", content: "-r dev/base.txt\n"),
            Dependabot::DependencyFile.new(name: "dev/base.txt", content: "-c pins.txt\n"),
            Dependabot::DependencyFile.new(name: "dev/pins.txt", content: "requests==2.31.0\ndjango==1.2.4\n"),
            python_version_file
          ]
        end
        let(:dependency_requirements) do
          [{ file: "dev/pins.txt", requirement: "==1.2.4", groups: [], source: nil }]
        end

        it "checks peer pins from constraints declared in the included file" do
          expect(latest_resolvable_version).to be_nil
        end
      end

      context "when a nested constraints tree has the same basename as a root requirements file" do
        let(:dependency_files) do
          [
            Dependabot::DependencyFile.new(
              name: "requirements.txt",
              content: "django==1.2.4\nrequests==2.31.0\n"
            ),
            Dependabot::DependencyFile.new(name: "services/api/constraints.txt", content: "-c requirements.txt\n"),
            Dependabot::DependencyFile.new(name: "services/api/requirements.txt", content: "requests==2.31.0\n"),
            python_version_file
          ]
        end
        let(:dependency_requirements) do
          [{ file: "requirements.txt", requirement: "==1.2.4", groups: [], source: nil }]
        end

        it "does not treat the exact root requirements file as a nested constraint by basename" do
          expect(latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
        end
      end

      context "with a compact short constraint option" do
        let(:constraints_file_content) { "-cnested/pins.txt\n" }

        it "follows the compact reference" do
          expect(latest_resolvable_version).to be_nil
        end
      end

      context "when only a constraints file declares nested pins" do
        let(:dependency_files) do
          [
            Dependabot::DependencyFile.new(name: "constraints.txt", content: "-c nested/pins.txt\n"),
            Dependabot::DependencyFile.new(name: "nested/pins.txt", content: "requests==2.31.0\ndjango==1.2.4\n"),
            python_version_file
          ]
        end
        let(:dependency_requirements) do
          [{ file: "nested/pins.txt", requirement: "==1.2.4", groups: [], source: nil }]
        end

        it "uses constraints files as traversal roots" do
          expect(latest_resolvable_version).to be_nil
        end
      end
    end

    context "when nested constraints belong to one of multiple pyprojects" do
      let(:requires_dist) { ["django>=1.2"] }
      let(:dependency_files) do
        [
          Dependabot::DependencyFile.new(
            name: "app/pyproject.toml",
            content: <<~TOML
              [project]
              dependencies = ["requests==2.31.0"]
              [tool.pip]
              constraints = ["constraints.txt"]
            TOML
          ),
          Dependabot::DependencyFile.new(name: "app/constraints.txt", content: "-c pins.txt\n"),
          Dependabot::DependencyFile.new(name: "app/pins.txt", content: "django==1.2.4\nrequests==2.31.0\n"),
          Dependabot::DependencyFile.new(
            name: "other/pyproject.toml",
            content: <<~TOML
              [project]
              dependencies = ["requests==2.31.1"]
              [tool.pip]
              constraints = ["constraints.txt"]
            TOML
          ),
          Dependabot::DependencyFile.new(name: "other/constraints.txt", content: "-c pins.txt\n"),
          Dependabot::DependencyFile.new(name: "other/pins.txt", content: "django==1.2.4\nrequests==2.31.1\n"),
          python_version_file
        ]
      end
      let(:dependency_requirements) do
        [{ file: "app/pins.txt", requirement: "==1.2.4", groups: [], source: nil }]
      end

      it "matches nested pins to their owning pyproject for normal and security updates" do
        expect(latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
        expect(resolver.lowest_resolvable_security_fix_version).not_to be_nil
      end
    end

    it "does not parse markers for unrelated metadata dependencies" do
      constraints_file.content = "requests==2.31.0\n"
      stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/")
        .to_return(
          status: 200,
          body: { info: { requires_dist: ["idna>=2; invalid marker syntax", "django<2"] } }.to_json
        )
      evaluator = Dependabot::Python::MarkerEvaluator.new
      allow(evaluator).to receive(:split_requirement_and_marker).and_call_original
      allow(Dependabot::Python::MarkerEvaluator).to receive(:new).and_return(evaluator)
      other_dependency = Dependabot::Dependency.new(
        name: "django",
        version: "1.2.4",
        requirements: dependency_requirements,
        package_manager: "pip"
      )
      target_resolver = described_class.new(
        dependency: other_dependency,
        dependency_files: dependency_files,
        credentials: credentials,
        ignored_versions: ignored_versions,
        security_advisories: security_advisories
      )

      expect(target_resolver.latest_resolvable_version).to be_nil
      expect(evaluator).to have_received(:split_requirement_and_marker).twice
    end

    it "does not share cached metadata across credential scopes" do
      stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/")
        .to_return(
          { status: 200, body: { info: { requires_dist: ["django==1.2.4"] } }.to_json },
          { status: 200, body: { info: { requires_dist: ["django>=1"] } }.to_json }
        )
      other_resolver = described_class.new(
        dependency: dependency,
        dependency_files: dependency_files,
        credentials: [],
        ignored_versions: ignored_versions,
        security_advisories: security_advisories
      )

      expect(latest_resolvable_version).to be_nil
      expect(other_resolver.latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
    end

    it "does not reuse metadata from a different registry" do
      version_finder = instance_double(
        Dependabot::Python::UpdateChecker::LatestVersionFinder,
        latest_version: Dependabot::Python::Version.new("3.2.4")
      )
      allow(Dependabot::Python::UpdateChecker::LatestVersionFinder).to receive(:new).and_return(version_finder)
      registry_finder = instance_double(Dependabot::Python::Package::PackageRegistryFinder)
      allow(Dependabot::Python::Package::PackageRegistryFinder).to receive(:new).and_return(registry_finder)
      allow(registry_finder).to receive(:registry_urls).and_return(
        ["https://pypi.org/simple/"], ["https://other.example/simple/"]
      )
      stub_request(:get, "https://other.example/pypi/requests/2.31.0/json/")
        .to_return(status: 200, body: { info: { requires_dist: ["django>=1"] } }.to_json)
      other_resolver = described_class.new(
        dependency: dependency,
        dependency_files: dependency_files,
        credentials: credentials,
        ignored_versions: ignored_versions,
        security_advisories: security_advisories
      )

      expect(latest_resolvable_version).to be_nil
      expect(other_resolver.latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
      expect(a_request(:get, "https://other.example/pypi/requests/2.31.0/json/")).to have_been_made.once
    end

    it "caches unsupported metadata responses across resolvers without changing their status" do
      stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/")
        .to_return(status: 404, body: "Not Found")
      other_resolver = described_class.new(
        dependency: dependency,
        dependency_files: dependency_files,
        credentials: credentials,
        ignored_versions: ignored_versions,
        security_advisories: security_advisories
      )

      expect(latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
      expect(other_resolver.latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
      expect(a_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/")).to have_been_made.once
    end

    it "allows updates on failed constraints-only metadata lookups without caching the failure" do
      metadata_request_count = 0
      stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/")
        .to_return do
          metadata_request_count += 1
          metadata_request_count == 1 ? { status: 503 } : { status: 200, body: { info: { requires_dist: [] } }.to_json }
        end
      other_resolver = described_class.new(
        dependency: dependency,
        dependency_files: dependency_files,
        credentials: credentials,
        ignored_versions: ignored_versions,
        security_advisories: security_advisories
      )

      expect(latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
      expect(other_resolver.latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
      expect(metadata_request_count).to eq(2)
    end

    it "allows updates when metadata for a constraints-only pin is unavailable" do
      stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/")
        .to_return(status: 403, body: "Forbidden")
      allow(Dependabot.logger).to receive(:warn).and_call_original

      expect(latest_resolvable_version).to eq(Gem::Version.new("3.2.4"))
      security_resolver = described_class.new(
        dependency: dependency,
        dependency_files: dependency_files,
        credentials: credentials,
        ignored_versions: ignored_versions,
        security_advisories: [
          Dependabot::SecurityAdvisory.new(
            dependency_name: dependency_name,
            package_manager: "pip",
            vulnerable_versions: [Dependabot::Python::Requirement.new("<= 2.1.0")]
          )
        ]
      )
      expect(security_resolver.lowest_resolvable_security_fix_version).to eq(Gem::Version.new("2.1.1"))
      expect(Dependabot.logger).to have_received(:warn)
        .with("Unexpected python dependency metadata response 403 for requests@2.31.0").at_least(:once)
    end

    context "when the pin is also declared in pyproject" do
      let(:dependency_files) { [constraints_file, pyproject_file, python_version_file] }
      let(:pyproject_file) do
        Dependabot::DependencyFile.new(
          name: "pyproject.toml",
          content: <<~TOML
            [project]
            dependencies = ["requests==2.31.0"]
            [tool.pip]
            constraints = ["constraints.txt"]
          TOML
        )
      end

      it "continues to block updates when pin metadata is unavailable" do
        stub_request(:get, "https://pypi.org/pypi/requests/2.31.0/json/")
          .to_return(status: 403, body: "Forbidden")

        expect(latest_resolvable_version).to be_nil
      end

      it "continues to block normal and security updates when registry discovery fails" do
        constraints_file.content = "--extra-index-url https://${PRIVATE_INDEX}/simple/\nrequests==2.31.0\n"
        expect(latest_resolvable_version).to be_nil
        expect(resolver.lowest_resolvable_security_fix_version).to be_nil
      end
    end

    context "when the pinned package requires the dependency in parentheses" do
      let(:requires_dist) { ["django (==1.2.4)"] }

      it { is_expected.to be_nil }
    end

    context "when the pinned package allows the candidate" do
      let(:requires_dist) { ["django>=1.2", "idna==99"] }

      it { is_expected.to eq(Gem::Version.new("3.2.4")) }
    end

    context "when the pinned package only requires the dependency for an unrelated marker" do
      let(:requires_dist) { ["django==1.2.4; extra == 'legacy'"] }

      it { is_expected.to eq(Gem::Version.new("3.2.4")) }
    end

    context "when the dependency is not declared in a constraints file" do
      let(:dependency_files) { [requirements_file, python_version_file] }
      let(:requirements_file) do
        Dependabot::DependencyFile.new(name: "requirements.txt", content: constraints_content)
      end
      let(:dependency_requirements) do
        [{ file: "requirements.txt", requirement: "==1.2.4", groups: [], source: nil }]
      end

      it { is_expected.to eq(Gem::Version.new("3.2.4")) }
    end
  end

  describe "#latest_resolvable_version_with_no_unlock" do
    subject { resolver.latest_resolvable_version_with_no_unlock }

    it { is_expected.to eq(Gem::Version.new("1.2.4")) }
  end

  describe "#lowest_resolvable_security_fix_version" do
    subject(:lowest_resolvable_security_fix_version) { resolver.lowest_resolvable_security_fix_version }

    let(:security_advisories) do
      [
        Dependabot::SecurityAdvisory.new(
          dependency_name: dependency_name,
          package_manager: "pip",
          vulnerable_versions: [Dependabot::Python::Requirement.new("<= 2.1.0")]
        )
      ]
    end

    it { is_expected.to eq(Gem::Version.new("2.1.1")) }

    context "with a .python-version file" do
      let(:dependency_files) { [requirements_file, python_version_file] }
      let(:python_version_content) { "3.11.0\n" }

      it { is_expected.to eq(Gem::Version.new("2.1.1")) }

      context "when the version is set to the oldest version of python supported by Dependabot" do
        let(:python_version_content) { "3.10.0\n" }

        it { is_expected.to eq(Gem::Version.new("2.1.1")) }
      end

      context "when version is set to a python version no longer supported by Dependabot" do
        let(:python_version_content) { "3.9.0\n" }

        it "raises a helpful error" do
          expect { lowest_resolvable_security_fix_version }.to raise_error(Dependabot::ToolVersionNotSupported) do |err|
            expect(err.message).to start_with(
              "Dependabot detected the following Python requirement for your project: '3.9.0'."
            )
          end
        end
      end
    end
  end
end
