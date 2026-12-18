set -e
cd /tmp
echo "[1] jdk"
curl -sSL -o j.tgz https://api.adoptium.net/v3/binary/latest/17/ga/linux/x64/jdk/hotspot/normal/eclipse
tar xzf j.tgz
export JAVA_HOME=$(ls -d /tmp/jdk-17* | head -1)
export PATH=$JAVA_HOME/bin:$PATH
echo "[2] cmdline-tools"
curl -sSL -o c.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip
unzip -q -o c.zip -d /tmp/cmdt
echo "[3] licenses"
yes | /tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk --licenses > /dev/null 2>&1 || true
echo "[4] sdk"
/tmp/cmdt/cmdline-tools/bin/sdkmanager --sdk_root=/tmp/sdk "platforms;android-35" "build-tools;35.0.0" > /tmp/sdk.log 2>&1
echo "[5] source"
mkdir -p /tmp/w && cd /tmp/w
curl -sSL -H "Authorization: token $T" https://api.github.com/repos/AbdoAlaa2025/wird-android/tarball/work/479-next -o /tmp/src.tar.gz
tar xzf /tmp/src.tar.gz --strip-components=1
echo "sdk.dir=/tmp/sdk" > local.properties
ls | head -5
echo "[6] build + tests"
./gradlew :app:testReleaseUnitTest :app:assembleRelease -PnoMinify --no-daemon --console=plain -g /tmp/.gradle
echo BUILD_DONE
ls -la app/build/outputs/apk/release/
