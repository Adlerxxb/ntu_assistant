/// App 基础信息（版本号与 pubspec.yaml 的 version 保持一致，手工同步）
///
/// 不引入 package_info_plus：项目坚持不新增依赖，版本号只在这里维护一份。
/// 发版时同步修改 pubspec.yaml 的 `version: x.y.z+n` 和下面的
/// [kAppVersion] / [kAppBuildNumber]，两处不一致属于发版事故。
const String kAppName = '通大课表';
const String kAppVersion = '0.1.1';
const String kAppBuildNumber = '2';
const String kAppVersionLabel = 'v$kAppVersion ($kAppBuildNumber)';
const String kAppTagline = '南通大学学生课表助手（非官方）';
