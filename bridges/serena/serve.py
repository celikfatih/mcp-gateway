"""Serves Serena's read-only code tools, with the project named in every call.

Serena's own server has one active project shared by all clients, so sessions behind the
gateway would switch each other's project.
"""
import os
import threading
from collections import OrderedDict
from pathlib import Path

from mcp.server.mcpserver.exceptions import ToolError
from mcp.server.transport_security import TransportSecuritySettings
from pydantic import create_model
from serena.agent import SerenaAgent
from serena.config.serena_config import SerenaConfig
from serena.mcp import FastMCP, SerenaFastMCPTool
from serena.project import Project

PROJECTS_DIR = Path("/projects")
MAX_LOADED_PROJECTS = int(os.environ.get("SERENA_MAX_LOADED_PROJECTS", "3"))
TOOLS = [
    "get_symbols_overview",
    "find_symbol",
    "find_referencing_symbols",
    "find_implementations",
    "find_declaration",
    "get_diagnostics_for_file",
    "search_for_pattern",
    "find_file",
    "list_dir",
    "read_file",
]

config = SerenaConfig(
    fixed_tools=TOOLS,
    # The projects are mounted read-only, so Serena's own files go to the data volume.
    project_serena_folder_location="/data/projects/$projectFolderName",
    trusted_project_path_patterns=[],
    ls_specific_settings={
        "java": {
            "jdtls_xmx": os.environ.get("SERENA_JAVA_HEAP", "1G"),
            "autobuild_enabled": False,
            "runtimes": [{"name": "JavaSE-25", "path": "/opt/jdk-25"}],
        }
    },
).with_headless_mode_overrides()
agent = SerenaAgent(serena_config=config)

# Serena's active project is process-wide, so calls run one at a time.
call_lock = threading.Lock()
loaded_projects: OrderedDict[str, Project] = OrderedDict()


def project_names() -> list[str]:
    return sorted(p.name for p in PROJECTS_DIR.iterdir() if p.is_dir() and not p.name.startswith("."))


def load_project(name: str) -> Project:
    """Returns the project, shutting down the least recently used ones to limit memory."""
    if name in loaded_projects:
        loaded_projects.move_to_end(name)
        return loaded_projects[name]
    if name not in project_names():
        raise ToolError(f"Unknown project '{name}'. Available: {', '.join(project_names())}")
    while len(loaded_projects) >= MAX_LOADED_PROJECTS:
        loaded_projects.popitem(last=False)[1].shutdown()
    project = Project.load(PROJECTS_DIR / name, serena_config=config)
    project.create_language_server_manager()
    loaded_projects[name] = project
    return project


def with_project_argument(tool_name: str) -> SerenaFastMCPTool:
    tool = SerenaFastMCPTool(agent.get_tool_by_name(tool_name), openai_tool_compatible=False, structured_output=False)
    run_in_active_project = tool.fn

    def run(project: str, **kwargs) -> str:
        with call_lock, agent.active_project_context(load_project(project)):
            return run_in_active_project(**kwargs)

    tool.fn = run
    tool.fn_metadata.arg_model = create_model(
        f"{tool_name}_arguments", __base__=tool.fn_metadata.arg_model, project=(str, ...)
    )
    project_schema = {"type": "string", "description": "Project folder name, as returned by list_projects."}
    tool.parameters["properties"] = {"project": project_schema, **tool.parameters["properties"]}
    tool.parameters["required"] = ["project", *tool.parameters.get("required", [])]
    return tool


mcp = FastMCP(name="Serena", tools=[with_project_argument(name) for name in TOOLS])


@mcp.tool()
def list_projects() -> list[str]:
    """Lists the code projects that the other tools can work on."""
    return project_names()


mcp.run(
    transport="streamable-http",
    host="0.0.0.0",
    port=8000,
    stateless_http=True,
    # The default DNS-rebinding guard only accepts localhost.
    transport_security=TransportSecuritySettings(allowed_hosts=["serena_mcp:8000"]),
)
