# Carbide::Controller — request-facing action host.
#
# A controller wraps one forge Request; each action is a method that
# returns a forge Response (usually via the render_* helpers). Actions
# are invoked through Route:Set dispatch with an action lambda:
#
#   routes.get("/users/:id", UsersController, -> (c) c.show)
#
# The action lambda stands in for dynamic method dispatch — Object#send
# is bodyless in both engines, so a symbol cannot be turned into a call.
#
# Top-level (no `in` namespace): namespaced bit classes are unreachable
# from consumers and specs — same convention as route.w.

use serializer
use strong_params
use template

+ Controller
  ro :request
  ro :params

  -> new(@request)
    @params = @request.params

  # --- Action filters (Rails-style before/after callbacks) ---
  #
  # Override in a subclass to return an array of filter lambdas; both
  # default to empty, so a controller with no filters dispatches its
  # action directly (behavior unchanged).
  #
  #   before_actions -> [ -> (c) ... ]
  #     Runs before the action, in order. A filter returns nil to
  #     continue, or a Response to HALT: the action and every remaining
  #     before filter are skipped, the after filters do NOT run, and the
  #     returned Response becomes the dispatch result. (Mirrors Rails: a
  #     before_action that renders or redirects halts the request.)
  #
  #   after_actions -> [ -> (c, resp) ... ]
  #     Runs after the action (only when no before filter halted), in
  #     order. Each filter receives the controller and the current
  #     Response; it may mutate the Response in place (status/headers/body
  #     are rw) and return nil to keep it, or return a new Response to
  #     replace it for the remaining filters and the caller.
  #
  # Filters are instance methods returning lambda arrays — the same
  # override pattern as Model#validations — because a symbol cannot be
  # turned into a method call (Object#send is bodyless in both engines)
  # and inherited class methods are invisible to compiled binaries. A
  # filter lambda receives the controller, so `-> (c) c.require_login`
  # calls a controller method. Build the array with push (a bare `[a, b]`
  # array-literal statement of lambda vars does not parse). Keep filter
  # lambdas free of captured per-request state — compiled closures that
  # capture class/instance values miscompile (same caution as route.w).
  -> before_actions
    []

  -> after_actions
    []

  # Invoke an action lambda against this controller instance, running the
  # before/after filter chain around it (see Action filters above). No
  # early `return`: an early return from a closure-bearing method corrupts
  # the self-hosted interpreter (same flag-style flow as route.w/model.w).
  -> dispatch(action)
    halted = nil
    bef = before_actions
    bn = bef.size
    bi = 0
    while bi < bn && halted == nil
      halted = bef[bi].call(self)
      bi += 1
    if halted != nil
      return halted
    response = action.call(self)
    aft = after_actions
    an = aft.size
    ai = 0
    while ai < an
      replacement = aft[ai].call(self, response)
      if replacement != nil
        response = replacement
      ai += 1
    response

  # --- Param access ---

  -> param(name)
    @params[name]

  # --- Strong parameters (mass-assignment protection) ---
  #
  # Wrap the request params for allow-listing before handing them to a
  # model — the Rails discipline of never mass-assigning raw client input
  # (see strong_params.w). `params` itself stays a plain hash (dispatch and
  # filters rely on that); strong-params is an opt-in layer on top.
  #
  #   attrs = strong_params.require(:post).permit([:title, :body])
  #   Model.create(Post, attrs)          # :id / :admin can't sneak in
  #
  # Keys ride in as an explicit array (carbide avoids varargs/kwargs), and
  # permit returns a plain filtered hash ready for Model.create/update.
  -> strong_params
    StrongParams.new(@params)

  # Convenience: allow-list the TOP-LEVEL params directly (for flat params,
  # e.g. from route segments), skipping the require(:model) nesting step.
  #   permit([:title, :body])   # => {title: ...} with only present keys
  -> permit(keys)
    strong_params.permit(keys)

  # --- Response helpers (forge Response factories) ---

  -> render_text(body)
    Response.text(body)

  -> render_html(body)
    Response.html(body)

  # JSON body via carbide's Serializer (both engines; core JSON.encode
  # is compiled-only). options: {status:} — explicit hash, not kwargs.
  #
  #   render_json(task.to_h)
  #   render_json({errors: task.errors}, {status: 422})
  -> render_json(data, options = {})
    status = options[:status] || 200
    Response.new({status: status, headers: {"Content-Type" => "application/json"}, body: Serializer.encode(data)})

  # Validation-failure convenience: 422 with an {"errors": [...]} body.
  -> render_errors(errors, options = {})
    status = options[:status] || 422
    render_json({errors: errors}, {status: status})

  # HTML page via the Template engine (template.w). Accepts a compiled
  # Template (compile once, render per request) or a raw template
  # string (compiled on the spot). options: {status:} — explicit hash,
  # not kwargs. A malformed template renders a plain-text 500 —
  # Template.compile returns nil for bad sources, and a broken view
  # must not take the process down.
  #
  #   render_template(page_template, {title: "Tasks", tasks: rows})
  -> render_template(template, params = {}, options = {})
    t = template
    if type(template) == "String"
      t = Template.compile(template)
    if t == nil
      Response.new({status: 500, headers: {"Content-Type" => "text/plain"}, body: "template compile error"})
    else
      status = options[:status] || 200
      Response.html(t.render(params), {status: status})

  -> redirect(location)
    Response.redirect(location)

  -> not_found(message = "Not Found")
    Response.not_found(message)
