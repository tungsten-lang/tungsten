# Optional Julia solvers. Only Julia.solve starts a child process.
use expression
use julia_expression
use jump
use sciml

+ Julia
  -> .project_dir
    project = Env.get("TUNGSTEN_JULIA_PROJECT")
    if project != nil && project != ""
      return File.expand_path(project)
    # In the tree walker __DIR__ can refer to the calling program.
    root = Env.get("TUNGSTEN_ROOT")
    if root != nil && File.exist?(root + "/bits/tungsten-julia/julia/solve.jl")
      return root + "/bits/tungsten-julia/julia"
    File.expand_path(__DIR__ + "/../julia")

  # Share startup and package loading across a mixed batch. The request
  # contains only data, and the child replaces it with a single response.
  -> .solve(models)
    return [] if models.size == 0
    requests = []
    models.each -> (model)
      requests.push(model.request)
    project = Julia.project_dir()
    raise "missing Julia worker in " + project unless File.exist?(project + "/solve.jl")
    local_dir = File.expand_path(project + "/../../../build/tungsten-julia")
    executable = Env.get("TUNGSTEN_JULIA")
    bundled = false
    if executable == nil || executable == ""
      bundled = File.exist?(local_dir + "/runtime/bin/julia")
      executable = bundled ? local_dir + "/runtime/bin/julia" : "julia"
    tmp = Tempfile.new("tungsten-julia")
    begin
      if tmp.write(JSON.encode(requests)) == false
        raise "could not write Julia request"
      args = [executable, "--startup-file=no", "--project=" + project, project + "/solve.jl", tmp.path]
      if bundled
        args.push(local_dir + "/depot")
      begin
        child = Process.spawn(args)
      rescue err
        raise "could not start Julia, set TUNGSTEN_JULIA to its executable path. " + err.to_s
      code = child.wait
      if code != 0
        raise "Julia exited with code " + code.to_s + ". Check stderr and instantiate " + project
      response = JSON.parse(tmp.read)
      if response["error"] != nil
        raise "Julia " + response["error"]
      rows = response["results"]
      if rows == nil || rows.size != models.size
        raise "incomplete Julia response"
      answers = []
      models.each_with_index -> (model, i)
        answers.push(model.solution(rows[i]))
      answers
    ensure
      tmp.close!()
