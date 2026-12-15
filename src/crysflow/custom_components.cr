require "json"
require "digest/sha256"
require "file_utils"

module Crysflow
  # Custom-component pipelines (ADR-0001, spike-validated):
  #
  # - **Pure components** compile to `wasm32-wasi` and run as subprocesses
  #   speaking JSON over stdio (Crystal's WASI event loop cannot open
  #   files, so stdio is the ABI, not a limitation workaround).
  # - **IO components** compile to native helpers speaking JSON-RPC/stdio.
  #
  # The server compiles on save (source-hash cache) and supervises helpers
  # with timeouts and crash isolation.
  module CustomComponents
    record Artifact, hash : String, wasm_path : String?, binary_path : String?

    def self.cache_dir : String
      ENV["CRYSFLOW_CUSTOM_CACHE"]? || File.join(Dir.tempdir, "crysflow-custom")
    end

    def self.source_hash(source : String) : String
      Digest::SHA256.hexdigest(source)
    end

    def self.compile(source : String, runtime : String) : Artifact
      hash = source_hash(source)
      dir = File.join(cache_dir, hash)
      FileUtils.mkdir_p(dir)
      src_path = File.join(dir, "component.cr")
      File.write(src_path, source)

      case runtime
      when "wasm"
        wasm_out = File.join(dir, "component.wasm")
        return Artifact.new(hash, wasm_out, nil) if File.exists?(wasm_out)

        wasi_sdk = ENV["WASI_SDK_PATH"]?
        # Preview1 sysroot only: the Crystal WASI event loop targets
        # wasi_snapshot_preview1; wasip2 imports (wasi:io/poll) do not load
        # under Node/Bun preview1 hosts.
        link_flags = wasi_sdk ? "-L#{File.join(wasi_sdk, "share/wasi-sysroot/lib/wasm32-wasi")}" : ""
        args = ["build", "--target", "wasm32-wasi", src_path, "-o", wasm_out]
        args += ["--link-flags=#{link_flags}"] unless link_flags.empty?
        run_compiler(args)
        Artifact.new(hash, wasm_out, nil)
      else
        bin_out = File.join(dir, "component")
        return Artifact.new(hash, nil, bin_out) if File.exists?(bin_out)

        run_compiler(["build", "--release", src_path, "-o", bin_out])
        Process.run("chmod", ["+x", bin_out])
        Artifact.new(hash, nil, bin_out)
      end
    end

    private def self.run_compiler(args : Array(String)) : Nil
      output = IO::Memory.new
      status = Process.run("crystal", args, output: output, error: output)
      unless status.success?
        raise Crysflow::UpstreamError.new("component compilation failed: #{output.to_s[0, 400]}")
      end
      nil
    end

    # Runs one compiled artifact: JSON request on stdin, JSON response on stdout.
    def self.invoke(
      artifact : Artifact,
      runtime : String,
      payload : JSON::Any,
      timeout : Time::Span = 30.seconds,
    ) : JSON::Any
      command : Array(String) = runtime == "wasm" ? wasm_command(artifact) : [artifact.binary_path.not_nil!]
      stdin = IO::Memory.new(payload.to_json)
      stdout = IO::Memory.new
      stderr = IO::Memory.new

      process = Process.new(command.first, command[1..], input: stdin,
        output: stdout, error: stderr)
      done = Channel(Bool).new(1)
      spawn do
        status = process.wait
        done.send(status.success?)
      end

      select
      when success = done.receive
        unless success
          raise Crysflow::UpstreamError.new("custom component exited with failure: #{stderr.to_s[0, 300]}")
        end
        JSON.parse(stdout.to_s)
      when timeout(timeout)
        process.terminate
        raise Crysflow::UpstreamError.new("custom component timed out after #{timeout.total_seconds}s")
      end
    end

    private def self.wasm_command(artifact : Artifact) : Array(String)
      wasm = artifact.wasm_path.not_nil!
      # Bun's native WASI preview1 host runs Crystal guests reliably
      # (Node's experimental WASI aborts Crystal guests with exit 71
      # before main — spike-verified). wasmtime also works when present.
      if bun = find_executable("bun")
        [bun, "run", wasm]
      elsif wasmtime = find_executable("wasmtime")
        [wasmtime, "run", wasm]
      elsif node = find_executable("node")
        [node, "--experimental-wasi-unstable-preview1", wasm_runner_script, wasm]
      else
        [wasm]
      end
    end

    @@runner_script : String?

    private def self.wasm_runner_script : String
      @@runner_script ||= begin
        path = File.join(cache_dir, "wasi_runner.mjs")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, <<-JS)
          import { readFileSync } from "node:fs";
          import { WASI } from "node:wasi";
          const wasi = new WASI({ version: "preview1", args: [], env: {}, preopens: {}, stdin: 0, stdout: 1, stderr: 2 });
          const source = readFileSync(process.argv[2]);
          const { instance } = await WebAssembly.instantiate(source, wasi.getImportObject());
          wasi.start(instance);
          JS
        path
      end
    end

    private def self.find_executable(name : String) : String?
      ENV["PATH"]?.try do |path_env|
        path_env.split(":").each do |dir|
          candidate = File.join(dir, name)
          return candidate if File::Info.executable?(candidate)
        end
        nil
      end
    end
  end
end
