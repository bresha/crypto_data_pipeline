import requests

COINGECKO_URL = "https://api.coingecko.com/api/v3/coins/markets"


def fetch_coins(vs_currency: str = "usd") -> list[dict]:
    response = requests.get(
        COINGECKO_URL,
        params={"vs_currency": vs_currency},
        timeout=10,
    )
    response.raise_for_status()
    return response.json()
