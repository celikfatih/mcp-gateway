"""Serves the council MCP over Streamable HTTP, because its own CLI only offers stdio."""
from council_mcp.server import mcp
from mcp.server.transport_security import TransportSecuritySettings

mcp.settings.host = "0.0.0.0"
mcp.settings.port = 8000
mcp.settings.stateless_http = True
# The default DNS-rebinding guard only accepts localhost.
mcp.settings.transport_security = TransportSecuritySettings(allowed_hosts=["council_mcp:8000"])

mcp.run(transport="streamable-http")
