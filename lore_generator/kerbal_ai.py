import os
import json
from typing import Dict
import openai
from pathlib import Path
from tinydb import TinyDB, Query

# Load API key from environment variable
openai.api_key = os.getenv("OPENAI_API_KEY")


SCRIPT_DIR = Path(".") / "scripts"
CREW_FILE = SCRIPT_DIR / "crewlist.txt"
LORE_FILE = SCRIPT_DIR / "crew_lore.txt"
CONVO_FILE = SCRIPT_DIR / "crew_convo.txt"
KERBAL_DB_PATH = Path("kerbals.json")  # Your TinyDB path


def generate_kerbal_profile(name: str, role: str, model="gpt-4o") -> Dict:
    prompt = f"""
You are helping to generate personality profiles for Kerbonauts in a humorous and slightly absurd space program. For each Kerbal, produce a unique, colorful character profile with the following attributes.

Use a light narrative tone that matches the quirky, bold spirit of the Kerbal universe. The responses should be imaginative, cohesive, and playable in a character-driven simulation. If needed, invent creative backstories or traits that still feel grounded in Kerbal Space Program lore.

Only use plain ASCII characters (e.g., ' instead of ’).

### Input
Name: {name}
Role: {role}

### Output
{{
  "alignment": "",
  "ego": "",
  "impulsiveness": "",
  "curiosity": "",
  "patience": "",
  "expertise_area": "",
  "training_level": "",
  "flight_style": "",
  "leadership_style": "",
  "nightmares": "",
  "preferred_environment": "",
  "beliefs": "",
  "theme_music": "",
  "quotes": "",
  "pet_peeve": "",
  "snack_preference": "",
  "appearance": "",
  "quirks": [],
  "fears": [],
  "hobby": "",
  "hearts_desire": "",
  "past_secret": "",
  "retirement_plans": "",
  "previous_job": "",
  "university_attended": "",
  "favorite_vacation_spot": "",
  "stress_response": "",
  "famous_for": "",
  "nickname": ""
}}
    """

    response = openai.chat.completions.create(
        model=model,
        messages=[
            {"role": "user", "content": prompt}
        ],
        temperature=1.0,
    )

    try:
        content = response.choices[0].message.content
        if content:
            return json.loads(content)
    except Exception as e:
        print("Error parsing response:", e)
        print("Raw response:", response)
    return {}

def generate_kerbal_story(crew_info: list, status: str, biome: str, model="gpt-4o") -> str:
    prompt = f"""
Using the following Kerbal Space Program crew details, vessel status, and current biome, write a short, funny, lore-friendly conversation amongst the crew members or, if there is only one crew member, describe an amusing incident or situation they find themselves in.
Crew:
{crew_info}
Vessel Status: {status}
Biome: {biome}

Provide only the character's name and their dialogue, as in the script for a play.
    """

    response = openai.chat.completions.create(
        model=model,
        messages=[{"role": "user", "content": prompt.strip()}],
        temperature=0.9
    )

    return response.choices[0].message.content.strip()


def load_crew(file_path: Path) -> list:
    if not os.path.exists(file_path):
        return []

    with open(file_path, 'r', encoding='utf-8') as f:
        return [line.strip() for line in f if line.strip()]

def load_kerbal_profile(db: TinyDB, name: str):
    Kerbal = Query()
    return db.table("kerbals").get(Kerbal.name == name)


if __name__ == "__main__":
    crew_list = load_crew(CREW_FILE)
    if not crew_list:
        print(f"Unable to load crew list from {CREW_FILE}. Please ensure the file exists and is formatted correctly.")
        exit(1)

    crew_info = []
    for crew_member in crew_list:
        name = crew_member.strip()
        profile = load_kerbal_profile(TinyDB(KERBAL_DB_PATH), name)
        if profile:
            member_info = {"name": name, "profile": profile}
            crew_info.append(member_info)
        else:
            print(f"⚠️ No profile found for {name} in kerbals.json")

    story = generate_kerbal_story(crew_info, status="Orbiting", biome="Kerbin's Grasslands")
    print(story)
    story_lines = [line for line in story.split('\n') if line.strip()]

    with open(CONVO_FILE, 'w', encoding='utf-8') as f:
        for line in story_lines:
            f.write(f"{line}\n")
