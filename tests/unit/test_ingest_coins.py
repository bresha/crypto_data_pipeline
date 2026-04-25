from unittest.mock import patch

import pandas as pd
import pytest
import requests

from crypto_data_pipeline.extract.ingest_coins import COINGECKO_URL, fetch_coins, to_df


def test_fetch_coins_returns_list_of_dicts(sample_api_response):

    class MockResponse:
        def json(self):
            return sample_api_response

        def raise_for_status(self):
            pass

    with patch(
        "crypto_data_pipeline.extract.ingest_coins.requests.get",
        return_value=MockResponse(),
    ) as mock_get:
        coins = fetch_coins()
        assert isinstance(coins, list)
        assert all(isinstance(coin, dict) for coin in coins)
        assert "id" in coins[0]

        mock_get.assert_called_once_with(
            COINGECKO_URL, params={"vs_currency": "usd"}, timeout=10
        )


def test_fetch_coins_raises_exception_on_http_error():

    class MockResponse:
        def raise_for_status(self):
            raise requests.HTTPError("HTTP Error")

    with patch(
        "crypto_data_pipeline.extract.ingest_coins.requests.get",
        return_value=MockResponse(),
    ):
        with pytest.raises(requests.HTTPError):
            fetch_coins()


def test_to_df(sample_api_response):
    df = to_df(sample_api_response)
    assert isinstance(df, pd.DataFrame)
    assert not df.empty
    assert set(df.columns) == {"id", "symbol", "name", "current_price"}
    assert df.iloc[0]["id"] == "bitcoin"
