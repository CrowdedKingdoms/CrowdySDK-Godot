#pragma once

#include <crowdy/graphql/http.hpp>

#include <memory>

namespace crowdy_godot {

// Sends up to four requests at the same time through p_transport, which must allow that, as
// CrowdyCPP's libcurl one does. CrowdyCPP's own worker sends one after another, so a page that
// reads four things would wait for four round trips. Requests may finish in any order.
std::shared_ptr<crowdy::graphql::IAsyncHttpTransport> make_parallel_transport(const std::shared_ptr<crowdy::graphql::IHttpTransport> &p_transport);

} // namespace crowdy_godot
