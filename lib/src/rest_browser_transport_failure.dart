/// Internal transport rejection, with no request or server data attached.
enum BrowserTransportRejection {
  requestTooLarge,
  invalidRequest,
  responseTooLarge,
  invalidResponse,
}
