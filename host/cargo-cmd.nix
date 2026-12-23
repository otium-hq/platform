# cargo-cmd runs the commands a Cargo.toml lists under [package.metadata.commands] (`cargo cmd checks`), which
# the Rust repos' CI calls. nixpkgs doesn't carry it.
{ rustPlatform, fetchCrate }:
rustPlatform.buildRustPackage rec {
  pname = "cargo-cmd";
  version = "0.3.1";
  src = fetchCrate {
    inherit pname version;
    hash = "sha256-AgwSYP8s17w12x5DEdxdqCaiDR7+TqZnLDiRM4oYN2A=";
  };
  cargoHash = "sha256-aegzwxPuWKISNVhgIqc+7CtoMSyO4ZgULafwyf3jqRk=";
}
