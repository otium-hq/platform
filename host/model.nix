# The home's model: llama.cpp's server with Glimmer on both GPUs, started as its measured test runs and served as
# "glimmer", for the home's model-router (otium.model = http://172.17.0.1:18080/v1, contextTokens 131072, inHome).
{ pkgs, ... }:
let
  file = "Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf";
  model = pkgs.fetchurl {
    url = "https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/resolve/3fd47b689ebdc2e160b537717cae869a85e1811a/${file}";
    sha256 = "638bff03d01a73b9a6efb869f8044e629f42664e947d1fc41956cdc192d584fa";
  };
in
{
  virtualisation.oci-containers.containers.model = {
    image = "ghcr.io/ggml-org/llama.cpp:measured";
    imageFile = pkgs.dockerTools.pullImage {
      imageName = "ghcr.io/ggml-org/llama.cpp";
      imageDigest = "sha256:e9f4ea45636bff0fee09f1f922ad8fdf8a23ed89ceb473ef3621a133cde1912c";
      hash = "sha256-HFZPOYKyLkpwnsRUnriBcKWr+Z72AebNZSw0leePtWs=";
      finalImageTag = "measured";
    };
    pull = "never";
    volumes = [ "${model}:/models/${file}:ro" ];
    # Reason: without --alias the API names the model by its file path, so OpenClaw, asking for "glimmer", reports a
    # route change in the owner's chat. The name changes nothing in the answers. -cram: a paused chat's saved state is
    # 0.5 to 2.8 GB, and one that doesn't fit is read again later, 10 to 14 s for each 10k tokens. -ctxcp, -cms: a chat
    # keeps up to 12 restore points of 78 MiB instead of 32, thinned out so the one at the end of the instructions stays
    cmd = [ "-m" "/models/${file}" "--alias" "glimmer" "--host" "0.0.0.0" "--port" "8080" "-c" "131072"
      # Reason: Mercury answers while Atlas is still writing. Both slots share one pool of 131,072 tokens and each may
      # use all of it; when the two need more, the newer one pauses and is read again later (--kv-unified-preempt)
      "-np" "2" "-kvu"
      "-ngl" "all" "-ts" "1,1" "-fit" "off" "-cram" "5120" "-ctxcp" "12" "-cms" "256" "--offline" "--no-ui" "--metrics"
      # Reason: now and then it thinks in circles for 20 minutes. Finished requests thought under 2,500 tokens;
      # past 4096 the server ends the thinking, and it has to answer
      "--reasoning-budget" "4096"
    ];
    ports = [ "172.17.0.1:18080:8080" ];
    devices = [ "nvidia.com/gpu=all" ];
    # Reason: it's the home's, and Docker puts containers in ci.slice unless told (limits.nix). 11g, swap-free: with the
    # store full the program peaked at 6.3 GiB; the rest is the model file's cache, given up first
    extraOptions = [ "--cgroup-parent=system.slice" "--memory=11g" "--memory-swap=11g" ];
  };
  # Reason: from a container to the host's own address is traffic to the host itself, which the firewall drops
  networking.firewall.interfaces.docker0.allowedTCPPorts = [ 18080 ];
  systemd.services.docker-model = {
    # Reason: docker sees the GPUs only once the CDI spec is written
    wants = [ "nvidia-container-toolkit-cdi-generator.service" ];
    after = [ "nvidia-container-toolkit-cdi-generator.service" ];
  };
}
