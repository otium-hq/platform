# The home's model service in a VM, with a stand-in server for llama.cpp and Glimmer (no GPU here, and the real
# image and model would drag 20 GB into every test): it runs in the home's slice with its RAM cap, answers on the
# docker bridge's address where the home's containers reach it, isn't reachable from the LAN, and comes back after
# it dies.
{ hostPkgs, ... }:
let
  # Reason: busybox's httpd answers the two paths model-router and the checks read, on llama-server's port
  standin = hostPkgs.dockerTools.buildImage {
    name = "model-standin";
    tag = "test";
    copyToRoot = [
      hostPkgs.busybox
      (hostPkgs.writeTextDir "www/health" ''{"status":"ok"}'')
      (hostPkgs.writeTextDir "www/v1/models" ''{"data":[{"id":"standin"}]}'')
    ];
    config.Cmd = [ "httpd" "-f" "-p" "8080" "-h" "/www" ];
  };
in
{
  name = "model";
  nodes = {
    lan = { pkgs, ... }: {
      virtualisation.vlans = [ 1 ];
      environment.systemPackages = [ pkgs.curl ];
    };
    tower = { lib, pkgs, ... }: {
      imports = [ ../model.nix ];
      virtualisation.vlans = [ 1 ];
      environment.systemPackages = [ pkgs.curl ];
      virtualisation.memorySize = 2048;
      virtualisation.docker.enable = true;
      virtualisation.oci-containers.backend = "docker";
      virtualisation.oci-containers.containers.model = {
        image = lib.mkForce "model-standin:test";
        imageFile = lib.mkForce standin;
        cmd = lib.mkForce [ ];
        volumes = lib.mkForce [ ];
        devices = lib.mkForce [ ];
      };
    };
  };
  testScript = ''
    start_all()
    tower.wait_for_unit("docker-model.service")
    tower.wait_until_succeeds("curl -sf http://172.17.0.1:18080/health", timeout=120)

    with subtest("it runs in the home's slice with its RAM cap, not in CI's"):
        pid = tower.succeed("docker inspect -f '{{.State.Pid}}' model").strip()
        tower.succeed(f"grep -q '^0::/system.slice/docker-' /proc/{pid}/cgroup")
        assert tower.succeed("docker inspect -f '{{.HostConfig.Memory}}' model").strip() == str(11 * 1024**3)

    with subtest("the home's containers reach it on the docker bridge, the LAN doesn't"):
        tower.succeed("ss -ltnH | awk '{print $4}' | grep -qx '172.17.0.1:18080'")
        tower.succeed("docker run --rm --entrypoint wget model-standin:test -qO- http://172.17.0.1:18080/v1/models | grep -q standin")
        lan.wait_for_unit("multi-user.target")
        lan.succeed("ping -c1 -W5 tower")
        lan.fail("curl -sf --max-time 5 http://tower:18080/health")

    with subtest("it comes back after it dies"):
        tower.succeed("docker kill model")
        tower.wait_until_succeeds("curl -sf http://172.17.0.1:18080/health", timeout=120)
  '';
}
