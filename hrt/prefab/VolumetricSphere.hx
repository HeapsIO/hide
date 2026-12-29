package hrt.prefab;

class VolumetricSphereObject extends h3d.scene.Object {

	public static var objects : Array<VolumetricSphereObject> = [];

	override function onAdd() {
		super.onAdd();
		objects.push(this);
	}

	override function onRemove() {
		objects.remove(this);
		super.onRemove();
	}
}

class VolumetricSphere extends Object3D {

	override function makeObject( parent3d : h3d.scene.Object ) : h3d.scene.Object {
		return new VolumetricSphereObject(parent3d);
	}

	static var _ = Prefab.register("volumetricSphere", VolumetricSphere);
}
