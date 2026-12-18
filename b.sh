set -e
export JAVA_HOME=$(ls -d ~/jdk-17* | head -1)
export ANDROID_HOME=$HOME/sdk
export ANDROID_SDK_ROOT=$HOME/sdk
export PATH=$JAVA_HOME/bin:$PATH
cd ~
if [ ! -d wird ]; then
  git -c credential.helper='!f() { echo username=x-access-token; echo password=$GIT_TOKEN; }; f' clone --depth 1 --branch work/479-next https://github.com/AbdoAlaa2025/wird-android.git wird
fi
cd ~/wird
echo "sdk.dir=$HOME/sdk" > local.properties
git log --oneline -1
./gradlew :app:assembleRelease -PnoMinify --no-daemon --console=plain
echo BUILD_DONE
ls -la app/build/outputs/apk/release/
