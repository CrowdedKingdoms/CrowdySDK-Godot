@tool
extends RefCounted
## The platform's public environments. An API address also decides which Studio website belongs
## to it.

const PRODUCTION := "https://ck.prod.crowdedkingdoms.com"
const DEVELOPMENT := "https://ck.dev.crowdedkingdoms.com"

const _NAMES := {PRODUCTION: "Production", DEVELOPMENT: "Development"}
const _WEB_CONSOLES := {
	PRODUCTION: "https://studio.crowdedkingdoms.com",
	DEVELOPMENT: "https://studio.dev.crowdedkingdoms.com",
}


## The API address of [param setting], the crowdy/api_url project setting: the SDK plays on
## production when it is empty.
static func resolve(setting: String) -> String:
	var url := setting.strip_edges().trim_suffix("/")
	return PRODUCTION if url.is_empty() else url


## The API address of an environment written as prod, dev or its address.
static func named(text: String) -> String:
	return {"prod": PRODUCTION, "dev": DEVELOPMENT}.get(text, resolve(text))


## The environments to choose from: the public ones, and [param current] when it is another.
static func choices(current: String) -> PackedStringArray:
	var urls := PackedStringArray([PRODUCTION, DEVELOPMENT])
	if current not in urls:
		urls.append(current)
	return urls


static func name_of(api_url: String) -> String:
	return _NAMES.get(api_url, api_url)


## The Studio website of [param api_url]; empty when it is not a public environment.
static func web_console(api_url: String) -> String:
	return _WEB_CONSOLES.get(api_url, "")
