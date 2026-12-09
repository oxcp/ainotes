import importlib.util
import os
from pathlib import Path
import sys
import tempfile
import types
import unittest
from unittest.mock import AsyncMock, Mock, patch


APP_PATH = Path(__file__).resolve().parent / "app" / "main.py"


def load_app(environment=None):
    spec = importlib.util.spec_from_file_location("agent_runtime", APP_PATH)
    module = importlib.util.module_from_spec(spec)
    with patch.dict(os.environ, environment or {}, clear=True), patch(
        "os.path.exists", return_value=False
    ):
        spec.loader.exec_module(module)
    return module


class ConfigurationTests(unittest.TestCase):
    def test_apim_is_the_only_model_endpoint(self):
        app = load_app({"AGENT_APIM_ENDPOINT": "https://gateway.example/foundry/"})
        self.assertEqual(app.LLM_BASE_URL, "https://gateway.example/foundry/openai/v1")

    def test_legacy_registration_settings_do_not_supply_a_model_endpoint(self):
        app = load_app({
            "FOUNDRY_PROJECT_ENDPOINT": "https://project.example/api/projects/test",
            "FOUNDRY_AGENT_NAME": "old-catalog-agent",
        })
        self.assertEqual(app.LLM_BASE_URL, "")
        self.assertFalse(hasattr(app, "FOUNDRY_PROJECT_ENDPOINT"))
        self.assertFalse(hasattr(app, "FOUNDRY_AGENT_NAME"))


class APIMRuntimeTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.app = load_app({"AGENT_ID": "local-agent"})
        self.client = self.app.APIMResponsesClient(
            "https://gateway.example/foundry/openai/v1",
            "test-model",
            "test-scope",
            "Be helpful.",
        )

    async def test_inference_initializes_once_without_catalog_registration(self):
        backend = types.SimpleNamespace(
            responses=types.SimpleNamespace(
                create=AsyncMock(return_value=types.SimpleNamespace(output_text="answer"))
            )
        )
        self.client._build_openai_client = Mock(return_value=backend)
        self.client._wrap_maf_agent = Mock(return_value=None)
        # A registration attempt must fail even when the SDK happens to be installed.
        with patch.dict(sys.modules, {"azure.ai.projects": None, "azure.ai.projects.aio": None}):
            self.assertEqual(await self.client.reflect("hello", []), "answer")
            self.assertEqual(await self.client.reflect("again", []), "answer")
        self.client._build_openai_client.assert_called_once_with()
        self.assertEqual(backend.responses.create.await_count, 2)

    async def test_unconfigured_apim_preserves_offline_simulation(self):
        self.client.base_url = ""
        self.assertEqual(
            await self.client.reflect("hello", []), "[Simulated] You said: hello"
        )

    async def test_direct_responses_preserves_recent_history_and_instructions(self):
        create = AsyncMock(return_value=types.SimpleNamespace(output_text="answer"))
        self.client._openai_client = types.SimpleNamespace(
            responses=types.SimpleNamespace(create=create)
        )
        history = [{"query": f"q{i}", "response": f"a{i}"} for i in range(6)]
        self.assertEqual(await self.client._reflect_openai("next", history), "answer")
        expected = []
        for turn in history[-5:]:
            expected.extend([
                {"role": "user", "content": turn["query"]},
                {"role": "assistant", "content": turn["response"]},
            ])
        expected.append({"role": "user", "content": "next"})
        create.assert_awaited_once_with(
            model="test-model", input=expected, instructions="Be helpful."
        )

    async def test_apim_auth_refreshes_bearer_and_closes_inference_credential(self):
        requests = []
        identity = types.ModuleType("azure.identity")
        credential = Mock()
        identity.DefaultAzureCredential = Mock(return_value=credential)
        provider = Mock(side_effect=["first-token", "refreshed-token"])
        identity.get_bearer_token_provider = Mock(return_value=provider)
        azure = types.ModuleType("azure")
        azure.__path__ = []
        httpx = types.ModuleType("httpx")
        httpx.Auth = object
        transport = types.SimpleNamespace(aclose=AsyncMock())
        httpx.AsyncClient = Mock(return_value=transport)
        openai = types.ModuleType("openai")
        backend = types.SimpleNamespace(close=AsyncMock())
        openai.AsyncOpenAI = Mock(return_value=backend)
        with patch.dict(sys.modules, {
            "azure": azure, "azure.identity": identity,
            "httpx": httpx, "openai": openai,
        }):
            self.client._openai_client = self.client._build_openai_client()
        openai.AsyncOpenAI.assert_called_once_with(
            base_url=self.client.base_url,
            api_key="workload-identity",
            http_client=transport,
        )
        identity.get_bearer_token_provider.assert_called_once_with(credential, "test-scope")
        auth = httpx.AsyncClient.call_args.kwargs["auth"]
        for _ in range(2):
            request = types.SimpleNamespace(headers={})
            list(auth.auth_flow(request))
            requests.append(request.headers["Authorization"])
        self.assertEqual(requests, ["Bearer first-token", "Bearer refreshed-token"])
        await self.client.close()
        backend.close.assert_awaited_once_with()
        transport.aclose.assert_awaited_once_with()
        credential.close.assert_called_once_with()

    def test_maf_agent_uses_local_agent_identity(self):
        framework = types.ModuleType("agent_framework")
        framework.__path__ = []
        framework.Agent = Mock()
        framework_openai = types.ModuleType("agent_framework.openai")
        framework_openai.OpenAIChatClient = Mock()
        backend = object()
        with patch.dict(sys.modules, {
            "agent_framework": framework,
            "agent_framework.openai": framework_openai,
        }):
            self.client._wrap_maf_agent(backend)
        framework.Agent.assert_called_once_with(
            client=framework_openai.OpenAIChatClient.return_value,
            name="local-agent",
            instructions="Be helpful.",
        )

    async def test_chat_state_survives_runtime_recreation(self):
        with tempfile.TemporaryDirectory(dir=APP_PATH.parents[1]) as state_dir:
            store = self.app.FileStateStore("local-agent", state_dir)
            backend = types.SimpleNamespace(reflect=AsyncMock(return_value="answer"))
            agent = self.app.ReflectionAgent(store, backend)
            await agent.initialize()
            result = await agent.reflect("hello")
            self.assertEqual(result["response"], "answer")
            self.assertEqual(result["reflection_count"], 1)
            restored = self.app.ReflectionAgent(
                self.app.FileStateStore("local-agent", state_dir), backend
            )
            await restored.initialize()
            self.assertTrue(restored.ready)
            self.assertEqual(restored.get_state()["history"], agent.get_state()["history"])
            self.assertEqual(restored.get_state()["reflection_count"], 1)


if __name__ == "__main__":
    unittest.main()
