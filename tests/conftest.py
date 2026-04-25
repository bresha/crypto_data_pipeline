import pytest


@pytest.fixture
def sample_api_response():
    return [
        {
            "id": "bitcoin",
            "symbol": "btc",
            "name": "Bitcoin",
            "current_price": 60000,
            "market_cap": 1200000000,
            "total_volume": 50000000,
            "price_change_24h": 100.0,
            "price_change_percentage_24h": 0.17,
            "last_updated": "2024-01-01T00:00:00Z",
        },
        {
            "id": "ethereum",
            "symbol": "eth",
            "name": "Ethereum",
            "current_price": 3000,
            "market_cap": 360000000,
            "total_volume": 20000000,
            "price_change_24h": 50.0,
            "price_change_percentage_24h": 1.69,
            "last_updated": "2024-01-01T00:00:00Z",
        },
    ]
