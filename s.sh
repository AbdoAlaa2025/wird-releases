set -e
cd ~
echo "[1/4] jdk"
curl -sSL -o j.tgz https://api.adoptium.net/v3/binary/latest/17/ga/linux/x64/jdk/hotspot/normal/eclipse
tar xzf j.tgz
export JAVA_HOME=$(ls -d ~/jdk-17* | head -1)
export PATH=$JAVA_HOME/bin:$PATH
java -version 2>&1 | head -2
echo "[2/4] cmdline-tools"
curl -sSL -o c.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip
unzip -q -o c.zip -d ~/cmdt
echo "[3/4] licenses"
yes | ~/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=$HOME/sdk --licenses > /dev/null 2>&1 || true
echo "[4/4] sdk packages"
~/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=$HOME/sdk "platforms;android-35" "build-tools;35.0.0" > /tmp/sdk.log 2>&1
ls ~/sdk/build-tools ~/sdk/platforms
echo SETUP_DONE
