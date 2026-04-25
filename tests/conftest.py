import pytest


@pytest.fixture
def sample_api_response():
    return [
        {"id": "bitcoin", "symbol": "btc", "name": "Bitcoin", "current_price": 60000},
        {"id": "ethereum", "symbol": "eth", "name": "Ethereum", "current_price": 3000},
    ]
