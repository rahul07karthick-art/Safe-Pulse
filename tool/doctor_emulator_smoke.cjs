// Startup check for the local Firebase emulator suite.
async function main() {
  const response = await fetch('http://127.0.0.1:4400/emulators');
  if (!response.ok) throw new Error('Emulator hub did not respond');
  const emulators = await response.json();
  for (const name of ['firestore', 'functions']) {
    if (!emulators[name]) throw new Error(`${name} emulator did not start`);
    console.log(`${name} emulator running`);
  }
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
