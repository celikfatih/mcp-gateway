# Serena MCP server: official image plus an adapter that lets every tool name its project.
FROM eclipse-temurin:25-jdk AS jdk25

FROM ghcr.io/oraios/serena:2.1.0
# Serena brings Java 21; projects on Java 25 need that JDK to resolve its classes.
COPY --from=jdk25 /opt/java/openjdk /opt/jdk-25

ENV SERENA_HOME=/data
# Downloaded here because at run time it takes minutes and the first Java call would time out.
RUN /workspaces/serena/.venv/bin/python -c "\
from solidlsp.language_servers.eclipse_jdtls import EclipseJDTLS; \
from solidlsp.settings import SolidLSPSettings; \
resources = EclipseJDTLS.ls_resources_dir(SolidLSPSettings(solidlsp_dir='/data')); \
EclipseJDTLS.DependencyProvider._setup_runtime_dependencies(resources, SolidLSPSettings.CustomLSSettings({}))"

COPY serve.py /opt/serve.py
EXPOSE 8000
ENTRYPOINT ["/workspaces/serena/.venv/bin/python", "/opt/serve.py"]
