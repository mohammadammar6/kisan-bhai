import requests
import os
import json

LAT = 12.9716
LON = 77.5946

API_KEY = os.getenv("WEATHER_API_KEY")
API_URL = "https://api.openweathermap.org/data/4.0/onecall/current"
params = {
    "lat": LAT,
    "lon": LON,
    "appid": API_KEY,
    "units": "metric"
}
try:
    response = requests.get(API_URL, params=params, timeout=15)
except requests.exceptions.Timeout:
    print("Request timed out. Please try again later.") 

# Print response details
print("Status Code:", response.status_code)
#print("Response:", response.json())

if response.status_code == 200:
    response_output = response.json()
    weather_data = response_output['data'][0]
    # Save the response to a JSON file
    print(weather_data)
    temp = weather_data['temp']
    print(f"Current temperature: {temp}°C")