@tool
extends VBoxContainer
## Signs a developer in: with email and password, an emailed link, or a provider the platform
## offers. The last two finish in the browser, which comes back to a [LoopbackListener].

const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")
const LoopbackListener := preload("res://addons/crowdy_sdk/editor/platform/loopback_listener.gd")
const StudioForm := preload("res://addons/crowdy_sdk/editor/ui/studio_form.gd")

var _session: StudioSession
## Open while a browser sign-in is awaited.
var _listener: LoopbackListener
var _email: LineEdit
var _password: LineEdit
var _link: LineEdit
var _providers := HBoxContainer.new()
var _status := Label.new()


func _init(session: StudioSession) -> void:
	_session = session

	var form := StudioForm.new()
	add_child(form)
	_email = form.add_text("Email")
	_password = form.add_text("Password", "", true)
	_password.text_submitted.connect(func(_text: String) -> void: _sign_in())

	var buttons := HBoxContainer.new()
	add_child(buttons)
	_add_button(buttons, "Sign in", _sign_in)
	_add_button(buttons, "Email me a sign-in link", _request_link)
	add_child(_providers)

	var link_form := StudioForm.new()
	add_child(link_form)
	_link = link_form.add_text("Sign-in link", "If the emailed link does not come back here, copy it from the email and paste it")
	_link.text_submitted.connect(_complete_link)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)
	# Signed in another way, or left the environment the browser signs in to.
	session.sign_in_changed.connect(func() -> void: _listener = null)


func _process(_delta: float) -> void:
	if _listener:
		_listener.poll()


## Offers the providers the platform has now; often it has none.
func load_providers() -> void:
	var result: CrowdyResult = await _session.identity.fetch_sign_in_providers().completed
	for button in _providers.get_children():
		button.queue_free()
	if result.ok:
		for provider: String in result.data:
			_add_button(_providers, "Continue with %s" % provider.capitalize(), _start_provider.bind(provider))


func _sign_in() -> void:
	await _finish(_session.identity.sign_in(_email.text.strip_edges(), _password.text))


func _request_link() -> void:
	_status.text = "Working..."
	_listener = LoopbackListener.new()
	_listener.returned.connect(func(parameters: Dictionary) -> void:
		_listener = null
		_complete_link(parameters.get("token", "")))
	var email := _email.text.strip_edges()
	var result: CrowdyResult = await _session.identity.request_sign_in_link(email, _listener.address).completed
	if result.ok:
		_status.text = "Open the link in the email on this computer."
		return
	# The platform may not send browsers to this machine; its own page is the default then, and
	# using the link there would spend it.
	_listener = null
	result = await _session.identity.request_sign_in_link(email).completed
	_status.text = "Copy the link in the email, without opening it, and paste it below. Then press Enter." if result.ok else _describe(result)


## [param link] is the emailed link, or only its token.
func _complete_link(link: String) -> void:
	await _finish(_session.identity.complete_sign_in_link(LoopbackListener.parameters_of(link).get("token", link)))


func _start_provider(provider: String) -> void:
	_status.text = "Working..."
	var listener := LoopbackListener.new()
	var started: CrowdyResult = await _session.identity.start_social_sign_in(provider, listener.address).completed
	if not started.ok:
		_status.text = _describe(started)
		return
	listener.returned.connect(func(parameters: Dictionary) -> void:
		_listener = null
		# The state proves the browser finished the sign-in started here, not someone else's.
		if parameters.get("state", "") != started.data.state or not parameters.has("code"):
			_status.text = "The browser did not finish this sign-in. Try again."
			return
		_finish(_session.identity.complete_social_sign_in(provider, parameters.code, parameters.state)))
	_listener = listener
	_status.text = "Finish signing in in the browser."
	OS.shell_open(started.data.authorize_url)


func _finish(request: CrowdyRequest) -> void:
	_status.text = "Signing in..."
	var result := await _session.sign_in_with(request)
	_status.text = "" if result.ok else _describe(result)
	if result.ok:
		_password.clear()
		_link.clear()


func _describe(result: CrowdyResult) -> String:
	return "%s (%s)" % [result.error_message, result.error_code]


func _add_button(parent: Control, text: String, pressed: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.pressed.connect(pressed)
	parent.add_child(button)
