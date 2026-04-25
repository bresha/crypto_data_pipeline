from crypto_data_pipeline.transform.transform_coins import (
    parse_coins,
)


def test_parse_coins_valid(sample_api_response):
    valid, errors = parse_coins(sample_api_response)
    assert len(valid) == 2
    assert len(errors) == 0
    assert valid[0].id == "bitcoin"


def test_parse_coins_invalid():
    invalid_data = [
        {
            "id": "bitcoin",
            "symbol": "btc",
            "name": "Bitcoin",
            # Missing current_price
            "market_cap": 1200000000,
            "total_volume": 50000000,
            "price_change_24h": 100.0,
            "price_change_percentage_24h": 0.17,
            "last_updated": "2024-01-01T00:00:00Z",
        }
    ]
    valid, errors = parse_coins(invalid_data)
    assert valid is not None
    assert errors is not None
    assert len(valid) == 0
    assert len(errors) == 1
