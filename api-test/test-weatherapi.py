import requests
import os

LAT = 12.9716
LON = 77.5946

# API_KEY = os.getenv("WEATHER_API_KEY")
API_KEY = "7b9c9db7fc9a632b2fec8cb855d1d95c"
#API_URL = "https://api.openweathermap.org/data/3.0/onecall"

# response = requests.get(API_URL, params={
#     "lat": LAT,
#     "lon": LON,
#     "appid": API_KEY,
#     "units": "metric"
# })

# # Print response details
# print("Status Code:", response.status_code)
# print("Response:", response.json())




# OpenWeather One Call API 4.0
URL = "https://api.openweathermap.org/data/4.0/onecall/current"

# Request parameters
params = {
    "lat": LAT,
    "lon": LON,
    "appid": API_KEY,
    "units": "metric"
}

print("Testing OpenWeather API...")

try:
    response = requests.get(
        URL,
        params=params,
        timeout=15
    )

    print("HTTP Status Code:", response.status_code)

    # Check API response
    if response.status_code == 200:

        data = response.json()

        # Extract weather information
        weather = data["data"][0]

        temperature = weather["temp"]
        feels_like = weather["feels_like"]
        humidity = weather["humidity"]
        wind_speed = weather["wind_speed"]
        description = weather["weather"][0]["description"]

        print("\nAPI TEST SUCCESSFUL!")
        print("--------------------------")

        print("Location:", data["timezone"])
        print("Temperature:", temperature, "°C")
        print("Feels Like:", feels_like, "°C")
        print("Humidity:", humidity, "%")
        print("Wind Speed:", wind_speed, "m/s")
        print("Weather:", description)

    else:
        print("API TEST FAILED!")
        print("Error:", response.text)

except requests.exceptions.Timeout:
    print("Request timed out!")

except requests.exceptions.RequestException as e:
    print("Connection error:", e)

except (KeyError, IndexError) as e:
    print("Unexpected API response:", e)
