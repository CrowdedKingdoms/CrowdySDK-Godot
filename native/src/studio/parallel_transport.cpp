#include "studio/parallel_transport.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <functional>
#include <utility>

namespace crowdy_godot {

namespace {

using crowdy::graphql::HttpOutcome;
using crowdy::graphql::HttpRequest;
using crowdy::graphql::IAsyncHttpTransport;
using crowdy::graphql::IHttpTransport;

// As many as the page that reads the most at once.
constexpr size_t WORKER_COUNT = 4;

class ParallelTransport final : public IAsyncHttpTransport {
public:
	explicit ParallelTransport(const std::shared_ptr<IHttpTransport> &p_transport) {
		for (Worker &worker : workers) {
			worker.transport = crowdy::graphql::makeThreadedAsyncTransport(p_transport);
		}
	}

	// Gives the request to the worker with the fewest.
	void sendAsync(const HttpRequest &p_request, std::function<void(HttpOutcome)> p_callback) override {
		Worker &worker = *std::min_element(workers.begin(), workers.end(), [](const Worker &p_a, const Worker &p_b) {
			return *p_a.open_requests < *p_b.open_requests;
		});
		++*worker.open_requests;
		worker.transport->sendAsync(p_request, [open_requests = worker.open_requests, callback = std::move(p_callback)](HttpOutcome p_outcome) {
			--*open_requests;
			callback(std::move(p_outcome));
		});
	}

private:
	struct Worker {
		std::shared_ptr<IAsyncHttpTransport> transport;
		// Shared with the callbacks, which run on the worker's thread.
		std::shared_ptr<std::atomic_int> open_requests = std::make_shared<std::atomic_int>(0);
	};

	std::array<Worker, WORKER_COUNT> workers;
};

} // namespace

std::shared_ptr<IAsyncHttpTransport> make_parallel_transport(const std::shared_ptr<IHttpTransport> &p_transport) {
	return std::make_shared<ParallelTransport>(p_transport);
}

} // namespace crowdy_godot
